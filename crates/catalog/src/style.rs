//! Learn my style: an Auto that learns from the photographer's own edits, on this Mac only.
//!
//! Each edited photo is described by a small feature vector (exposure settings, statistics of its
//! unedited embedded preview, and photo analysis), and its edit by the global slider values it ended
//! up with (white balance as an offset from as shot, in mireds and tint, so "warmer than the camera"
//! carries across scenes). A new photo gets the distance-weighted average of its nearest edited
//! neighbours: a proposal, never an automatic edit. Features are cached per photo.

use rusqlite::{params, OptionalExtension};
use serde::Serialize;

use crate::{Catalog, CatalogError, Result, Settings};

/// Global sliders the style model learns (white balance is handled separately).
pub const STYLE_KEYS: [&str; 11] = [
    "exposure",
    "contrast",
    "highlights",
    "shadows",
    "whites",
    "blacks",
    "texture",
    "clarity",
    "dehaze",
    "vibrance",
    "saturation",
];

/// Bumped when the feature vector changes, so cached rows are recomputed.
const FEATURE_VERSION: i64 = 1;
/// Fewer edited photos than this and the model says so instead of guessing.
pub const MIN_EXAMPLES: usize = 20;
const K: usize = 8;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StyleChange {
    pub key: String,
    pub from: f32,
    pub to: f32,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StylePrediction {
    pub changes: Vec<StyleChange>,
    /// Edited photos the prediction blends.
    pub based_on: usize,
    /// "high", "medium" or "low", from how close the neighbours are.
    pub confidence: &'static str,
    /// The nearest edited photos, nearest first (up to 4).
    pub examples: Vec<i64>,
    /// Edited photos available to learn from.
    pub edited: usize,
}

/// A photo's feature vector and, when its edit uses a custom white balance, the camera's.
type Features = (Vec<f32>, Option<(f32, f32)>);

struct Example {
    id: i64,
    features: Vec<f32>,
    targets: Vec<f32>,
}

fn stable_hash(s: &str) -> u64 {
    // FNV-1a: stable across runs and platforms (unlike the std hasher).
    s.bytes().fold(0xcbf2_9ce4_8422_2325u64, |h, b| {
        (h ^ b as u64).wrapping_mul(0x100_0000_01b3)
    })
}

fn blob(v: &[f32]) -> Vec<u8> {
    v.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn unblob(b: &[u8]) -> Vec<f32> {
    b.as_chunks::<4>()
        .0
        .iter()
        .map(|c| f32::from_le_bytes(*c))
        .collect()
}

/// Statistics of the unedited look: mean, 5th/50th/95th percentile luma, warm and green lean,
/// mean saturation (all 0-1 scale).
pub fn image_stats(img: &image::RgbImage) -> [f32; 7] {
    let mut lum: Vec<f32> = Vec::with_capacity((img.width() * img.height()) as usize);
    let (mut warm, mut green, mut sat) = (0f32, 0f32, 0f32);
    for p in img.pixels() {
        let [r, g, b] = p.0.map(|v| v as f32 / 255.0);
        lum.push(0.2126 * r + 0.7152 * g + 0.0722 * b);
        warm += r - b;
        green += g - (r + b) / 2.0;
        let (mx, mn) = (r.max(g).max(b), r.min(g).min(b));
        sat += if mx > 0.0 { (mx - mn) / mx } else { 0.0 };
    }
    let n = lum.len().max(1) as f32;
    let mean = lum.iter().sum::<f32>() / n;
    lum.sort_by(|a, b| a.total_cmp(b));
    let q = |f: f32| {
        lum.get(((lum.len() as f32 - 1.0) * f) as usize)
            .copied()
            .unwrap_or(0.0)
    };
    [mean, q(0.05), q(0.5), q(0.95), warm / n, green / n, sat / n]
}

impl Catalog {
    fn style_features(&self, id: i64) -> Result<Option<Features>> {
        let cached: Option<(Vec<u8>, Option<f64>, Option<f64>)> = self
            .conn
            .query_row(
                "SELECT features, as_shot_t, as_shot_tint FROM style_features WHERE image_id = ?1 AND version = ?2",
                params![id, FEATURE_VERSION],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?;
        if let Some((f, t, n)) = cached {
            return Ok(Some((
                unblob(&f),
                t.zip(n).map(|(t, n)| (t as f32, n as f32)),
            )));
        }
        let Some(img) = self.image(id)? else {
            return Ok(None);
        };
        let Ok(preview) =
            pe_preview::quick_image(std::path::Path::new(&img.path), img.orientation, 256)
        else {
            return Ok(None);
        };
        let st = image_stats(&preview);
        let a = self.analysis(id)?;
        let mut f = vec![
            img.iso
                .map_or(0.5, |v| (v.max(50) as f32).ln() / 6400f32.ln()),
            img.exposure_time
                .map_or(0.5, |v| (v.max(1e-5).log2() as f32 + 13.0) / 16.0),
            img.f_number.map_or(0.3, |v| v as f32 / 16.0),
            img.focal_length
                .map_or(0.5, |v| (v.max(1.0) as f32).ln() / 400f32.ln()),
        ];
        f.extend(st);
        f.push(
            a.as_ref()
                .map_or(0.0, |a| (a.faces.len() as f32).min(3.0) / 3.0),
        );
        f.push(a.as_ref().and_then(|a| a.aesthetics).unwrap_or(0.0) as f32);
        let mut buckets = [0f32; 8];
        if let Some(a) = &a {
            for l in &a.labels {
                buckets[(stable_hash(&l.name) % 8) as usize] += l.confidence as f32;
            }
        }
        f.extend(buckets.map(|b| b.min(1.0)));
        // The camera's white balance, only needed when the edit sets a custom one (decoding is slow).
        let s = self.develop_settings(id)?;
        let as_shot = match s.white_balance {
            pe_pipeline::settings::WhiteBalance::Custom { .. } => pe_raw::decode_file(&img.path)
                .ok()
                .and_then(|fr| pe_pipeline::wb::temperature_of(&fr.xyz_to_cam, fr.wb)),
            _ => None,
        };
        self.conn.execute(
            "INSERT OR REPLACE INTO style_features (image_id, version, features, as_shot_t, as_shot_tint)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![id, FEATURE_VERSION, blob(&f), as_shot.map(|a| a.0 as f64), as_shot.map(|a| a.1 as f64)],
        )?;
        Ok(Some((f, as_shot)))
    }

    /// What an edit chose, as learnable numbers: the style sliders, then white balance as
    /// (mired offset, tint offset) from as shot (0, 0 when white balance is as shot).
    fn style_targets(s: &Settings, as_shot: Option<(f32, f32)>) -> Vec<f32> {
        let mut t: Vec<f32> = STYLE_KEYS
            .iter()
            .map(|k| pe_develop::value_of(s, k).unwrap_or(0.0))
            .collect();
        let (dm, dt) = match (&s.white_balance, as_shot) {
            (pe_pipeline::settings::WhiteBalance::Custom { temperature, tint }, Some((at, an))) => {
                (1e6 / *temperature - 1e6 / at, *tint - an)
            }
            _ => (0.0, 0.0),
        };
        t.push(dm);
        t.push(dt);
        t
    }

    fn edited_photos(&self, limit: usize) -> Result<Vec<i64>> {
        let default = pe_develop::digest(&Settings::default());
        let mut st = self.conn.prepare(
            "SELECT d.image_id FROM develop d WHERE d.digest <> ?1
             ORDER BY (SELECT MAX(h.created_at) FROM history h WHERE h.image_id = d.image_id) DESC LIMIT ?2",
        )?;
        let ids = st.query_map(params![default, limit as i64], |r| r.get(0))?;
        Ok(ids.collect::<rusqlite::Result<_>>()?)
    }

    /// Predict a photo's global sliders from the photographer's own edits. `as_shot` is the
    /// photo's camera white balance (the app knows it), so a learnt warmth becomes a temperature.
    pub fn predict_style(
        &mut self,
        image_id: i64,
        as_shot: Option<(f32, f32)>,
    ) -> Result<StylePrediction> {
        let ids = self.edited_photos(500)?;
        let mut examples = Vec::new();
        for id in ids.into_iter().filter(|&i| i != image_id) {
            if let Some((features, shot)) = self.style_features(id)? {
                let s = self.develop_settings(id)?;
                examples.push(Example {
                    id,
                    features,
                    targets: Self::style_targets(&s, shot),
                });
            }
        }
        let edited = examples.len();
        let Some((query, _)) = self.style_features(image_id)? else {
            return Err(CatalogError::Invalid("this photo can't be read".into()));
        };
        if edited < MIN_EXAMPLES {
            return Ok(StylePrediction {
                changes: vec![],
                based_on: 0,
                confidence: "low",
                examples: vec![],
                edited,
            });
        }
        // Standardise each feature over the examples so no one feature dominates.
        let d = query.len();
        let mut mean = vec![0f32; d];
        let mut sd = vec![0f32; d];
        for e in &examples {
            for (m, f) in mean.iter_mut().zip(&e.features) {
                *m += f / edited as f32;
            }
        }
        for e in &examples {
            for ((s, f), m) in sd.iter_mut().zip(&e.features).zip(&mean) {
                *s += (f - m).powi(2) / edited as f32;
            }
        }
        let sd: Vec<f32> = sd.iter().map(|v| v.sqrt().max(1e-3)).collect();
        let z = |f: &[f32]| -> Vec<f32> { (0..d).map(|j| (f[j] - mean[j]) / sd[j]).collect() };
        let q = z(&query);
        let mut near: Vec<(f32, &Example)> = examples
            .iter()
            .map(|e| {
                let ze = z(&e.features);
                (
                    (0..d).map(|j| (q[j] - ze[j]).powi(2)).sum::<f32>().sqrt(),
                    e,
                )
            })
            .collect();
        near.sort_by(|a, b| a.0.total_cmp(&b.0));
        near.truncate(K);
        // Inverse-square weights: the closest edits dominate, so the blend isn't pulled to the middle.
        let weights: Vec<f32> = near
            .iter()
            .map(|(dist, _)| 1.0 / (dist * dist + 0.05))
            .collect();
        let wsum: f32 = weights.iter().sum();
        let nt = near[0].1.targets.len();
        let mut pred = vec![0f32; nt];
        for ((_, e), w) in near.iter().zip(&weights) {
            for (p, t) in pred.iter_mut().zip(&e.targets) {
                *p += t * w / wsum;
            }
        }
        let mean_dist = near.iter().map(|(dist, _)| dist).sum::<f32>() / near.len() as f32;
        // In standardised units, sqrt(d) is the typical distance between unrelated photos.
        let rel = mean_dist / (d as f32).sqrt();
        let confidence = if rel < 0.6 {
            "high"
        } else if rel < 0.9 {
            "medium"
        } else {
            "low"
        };

        let current = self.develop_settings(image_id)?;
        let mut changes = Vec::new();
        let specs = pe_develop::params();
        for (i, key) in STYLE_KEYS.iter().enumerate() {
            let from = pe_develop::value_of(&current, key).unwrap_or(0.0);
            let spec = specs.iter().find(|p| p.key == *key);
            let (lo, hi, step) =
                spec.map_or((-100.0, 100.0, 1.0), |p| (p.min, p.max, p.step.max(0.01)));
            let to = ((pred[i] / step).round() * step).clamp(lo, hi);
            if (to - from).abs() >= step {
                changes.push(StyleChange {
                    key: key.to_string(),
                    from,
                    to,
                });
            }
        }
        if let Some((at, an)) = as_shot {
            let (dm, dt) = (pred[nt - 2], pred[nt - 1]);
            if dm.abs() > 5.0 || dt.abs() > 2.0 {
                let (cur_t, cur_n) = match current.white_balance {
                    pe_pipeline::settings::WhiteBalance::Custom { temperature, tint } => {
                        (temperature, tint)
                    }
                    _ => (at, an),
                };
                let t = (1e6 / (1e6 / at + dm)).clamp(2000.0, 25000.0);
                let n = (an + dt).clamp(-150.0, 150.0);
                changes.insert(
                    0,
                    StyleChange {
                        key: "tint".into(),
                        from: cur_n,
                        to: n.round(),
                    },
                );
                changes.insert(
                    0,
                    StyleChange {
                        key: "temperature".into(),
                        from: cur_t,
                        to: (t / 50.0).round() * 50.0,
                    },
                );
            }
        }
        Ok(StylePrediction {
            changes,
            based_on: near.len(),
            confidence,
            examples: near.iter().take(4).map(|(_, e)| e.id).collect(),
            edited,
        })
    }
}

/// How well "Auto (my style)" predicts the photographer's own edits (evals). Leave-one-out: each edited
/// photo is predicted from the others (`predict_style` already leaves the photo out).
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StyleEval {
    /// Edited photos scored (those the model could predict for).
    pub photos: usize,
    /// Mean absolute error per slider: the model, Fixtone's defaults, and the mean of your other edits.
    pub keys: Vec<StyleKeyError>,
    /// Predictions by stated confidence, with the model's mean error across keys (normalised by range).
    pub by_confidence: Vec<(String, usize, f32)>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StyleKeyError {
    pub key: String,
    pub model: f32,
    pub defaults: f32,
    pub mean_of_others: f32,
}

impl Catalog {
    /// Score style predictions against the edits they should reproduce. Writes only the feature cache,
    /// so run it on a copy of the catalog.
    pub fn style_eval(&mut self) -> Result<StyleEval> {
        let ids = self.edited_photos(500)?;
        let specs: Vec<pe_develop::ParamSpec> = STYLE_KEYS
            .iter()
            .filter_map(|k| pe_develop::params().iter().find(|p| p.key == *k).cloned())
            .collect();
        let value = |s: &Settings, k: &str| pe_develop::value_of(s, k).unwrap_or(0.0);
        let actual: Vec<(i64, Vec<f32>)> = ids
            .iter()
            .filter_map(|&id| {
                self.develop_settings(id)
                    .ok()
                    .map(|s| (id, STYLE_KEYS.iter().map(|k| value(&s, k)).collect()))
            })
            .collect();
        let defaults: Vec<f32> = STYLE_KEYS
            .iter()
            .map(|k| value(&Settings::default(), k))
            .collect();
        let n = STYLE_KEYS.len();
        let (mut model, mut dflt, mut mean) = (vec![0f32; n], vec![0f32; n], vec![0f32; n]);
        let mut conf: std::collections::BTreeMap<&'static str, (usize, f32)> = Default::default();
        let mut scored = 0usize;
        for (id, truth) in &actual {
            let Ok(p) = self.predict_style(*id, None) else {
                continue;
            };
            if p.based_on == 0 {
                continue;
            }
            scored += 1;
            let mut err_norm = 0f32;
            for (i, k) in STYLE_KEYS.iter().enumerate() {
                let predicted = p
                    .changes
                    .iter()
                    .find(|c| c.key == *k)
                    .map_or(truth[i], |c| c.to);
                let others: Vec<f32> = actual
                    .iter()
                    .filter(|(o, _)| o != id)
                    .map(|(_, t)| t[i])
                    .collect();
                let m = if others.is_empty() {
                    defaults[i]
                } else {
                    others.iter().sum::<f32>() / others.len() as f32
                };
                model[i] += (predicted - truth[i]).abs();
                dflt[i] += (defaults[i] - truth[i]).abs();
                mean[i] += (m - truth[i]).abs();
                let range = specs
                    .iter()
                    .find(|s| s.key == *k)
                    .map_or(1.0, |s| (s.max - s.min).max(1e-6));
                err_norm += (predicted - truth[i]).abs() / range;
            }
            let e = conf.entry(p.confidence).or_default();
            e.0 += 1;
            e.1 += err_norm / n as f32;
        }
        let d = scored.max(1) as f32;
        Ok(StyleEval {
            photos: scored,
            keys: STYLE_KEYS
                .iter()
                .enumerate()
                .map(|(i, k)| StyleKeyError {
                    key: k.to_string(),
                    model: model[i] / d,
                    defaults: dflt[i] / d,
                    mean_of_others: mean[i] / d,
                })
                .collect(),
            by_confidence: conf
                .into_iter()
                .map(|(c, (n, e))| (c.to_string(), n, e / n.max(1) as f32))
                .collect(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{DevelopCommand, ImportOptions, Query};

    /// A photographer who brightens dark photos and darkens bright ones, consistently.
    #[test]
    fn learns_exposure_from_brightness() {
        let t = tempfile::tempdir().unwrap();
        let src = t.path().join("p");
        std::fs::create_dir_all(&src).unwrap();
        let n = 30u8;
        for i in 0..n {
            let v = 20 + i * 7; // 20..223
            image::RgbImage::from_pixel(64, 48, image::Rgb([v, v, v]))
                .save(src.join(format!("IMG_{i:02}.jpg")))
                .unwrap();
        }
        image::RgbImage::from_pixel(64, 48, image::Rgb([30, 30, 30]))
            .save(src.join("NEW.jpg"))
            .unwrap();
        let mut cat = Catalog::create(&t.path().join("lib.pecat")).unwrap();
        cat.import(&[src], &ImportOptions::default(), &mut |_| {})
            .unwrap();
        let rows = cat.images(&Query::default()).unwrap();
        let mut target = 0;
        for r in &rows {
            if r.name == "NEW.jpg" {
                target = r.id;
                continue;
            }
            let i: f32 = r.name[4..6].parse().unwrap();
            let v = 20.0 + i * 7.0;
            // Exposure that lands mid-grey: +1.5 for the darkest, -1.2 for the brightest.
            let exposure = ((118.0 - v) / 100.0 * 1.4 * 100.0).round() / 100.0;
            cat.develop_execute(
                &[r.id],
                &DevelopCommand::Set {
                    settings: Settings {
                        exposure,
                        contrast: 10.0,
                        ..Default::default()
                    },
                    label: None,
                },
            )
            .unwrap();
        }
        let p = cat.predict_style(target, None).unwrap();
        assert_eq!(p.edited, n as usize);
        let exp = p
            .changes
            .iter()
            .find(|c| c.key == "exposure")
            .expect("exposure suggested");
        assert!(
            exp.to > 0.9,
            "a dark photo should be brightened, got {}",
            exp.to
        );
        let con = p
            .changes
            .iter()
            .find(|c| c.key == "contrast")
            .expect("contrast learnt");
        assert!((con.to - 10.0).abs() < 1.5);
        assert!(p.based_on > 0 && !p.examples.is_empty());

        // With too few examples it declines.
        let mut few = Catalog::open(&t.path().join("lib.pecat")).unwrap();
        few.conn
            .execute(
                "DELETE FROM develop WHERE image_id IN (SELECT image_id FROM develop LIMIT 20)",
                [],
            )
            .unwrap();
        let p = few.predict_style(target, None).unwrap();
        assert!(p.changes.is_empty() && p.edited < MIN_EXAMPLES);
    }
}
