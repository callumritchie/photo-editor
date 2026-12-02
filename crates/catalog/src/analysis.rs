//! Photo analysis: what an on-device pass (Apple Vision in the app) found in each photo, and what the
//! library derives from it: culling badges, burst and near-duplicate groups, and the best pick of a group.
//!
//! The analyser runs outside this crate and hands results in as an [`Analysis`]. Everything here is
//! metadata about the photo; nothing changes its pixels. Rows carry the analyser's version, so a newer
//! analyser can redo old rows ([`Catalog::pending_analysis`]).
//!
//! Scores:
//! - `focus` is 0–1 from [`focus_measure`] on the sharpest face, or on the salient region when there
//!   are no faces. Below [`SOFT_FOCUS`] a photo is "soft".
//! - `eyesOpen` per face is 0–1 (1 = wide open). A face below [`EYES_CLOSED`] counts as closed.
//! - `aesthetics` is the analyser's overall score, -1–1.
//! - `featurePrint` is an image embedding; photos whose prints are close look alike.

use std::collections::HashMap;

use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};

use pe_pipeline::matching::Region;

use crate::{time, Catalog, CatalogError, Result};

/// Focus below this is "soft focus".
pub const SOFT_FOCUS: f64 = 0.3;
/// Eye openness below this is "eyes closed".
pub const EYES_CLOSED: f64 = 0.25;

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Face {
    /// Box in fractions of the oriented frame, origin top-left.
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    pub eyes_open: Option<f64>,
    pub focus: Option<f64>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Label {
    pub name: String,
    pub confidence: f64,
}

/// What the analyser found in one photo.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Analysis {
    pub version: u32,
    pub faces: Vec<Face>,
    pub focus: Option<f64>,
    pub aesthetics: Option<f64>,
    /// A document, screenshot or receipt rather than a photograph.
    pub utility: bool,
    /// Horizon tilt in degrees (positive = counter-clockwise), when one was found.
    pub horizon: Option<f64>,
    /// Most salient region [x, y, w, h] in fractions of the frame.
    pub saliency: Option<[f64; 4]>,
    pub labels: Vec<Label>,
    /// Text recognised in the photo.
    pub text: Option<String>,
    pub feature_print: Option<Vec<f32>>,
}

impl Analysis {
    pub fn eyes_closed(&self) -> bool {
        self.faces
            .iter()
            .any(|f| f.eyes_open.is_some_and(|e| e < EYES_CLOSED))
    }

    pub fn soft_focus(&self) -> bool {
        self.focus.is_some_and(|f| f < SOFT_FOCUS)
    }
}

/// The per-photo summary the grid draws badges from.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalysisBadges {
    pub faces: i64,
    pub eyes_closed: bool,
    pub soft_focus: bool,
    pub aesthetics: Option<f64>,
    pub utility: bool,
    pub best: bool,
}

/// Photos that look alike and were taken close together, best first.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SimilarGroup {
    pub image_ids: Vec<i64>,
    pub best: i64,
    /// Seconds from the first to the last capture.
    pub span_seconds: f64,
}

#[derive(Debug, Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct GroupOptions {
    /// Largest gap between neighbouring captures, in seconds.
    pub max_gap_seconds: f64,
    /// Largest feature-print distance between neighbours. Vision's prints are unit length: the same
    /// frame saved twice measured 0.30 and different scenes 0.76 or more (median 1.06) on the sample
    /// set, so 0.6 keeps bursts together without merging scenes.
    pub max_distance: f64,
}

impl Default for GroupOptions {
    fn default() -> Self {
        Self {
            max_gap_seconds: 5.0,
            max_distance: 0.6,
        }
    }
}

/// A photo waiting for analysis.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingPhoto {
    pub id: i64,
    pub path: String,
    pub orientation: u8,
}

#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalysisProgress {
    pub done: i64,
    pub total: i64,
}

/// Variance of the Laplacian of an 8-bit grey image, mapped to 0–1. A standard sharpness measure
/// (Pech-Pacheco et al. 2000). Give it a crop resampled to a fixed size (the app uses 256 px on the
/// long side) so scores compare across photos.
pub fn focus_measure(grey: &[u8], w: usize, h: usize) -> f64 {
    if w < 3 || h < 3 || grey.len() < w * h {
        return 0.0;
    }
    let mut sum = 0.0f64;
    let mut sum2 = 0.0f64;
    let mut n = 0.0f64;
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let c = grey[y * w + x] as f64;
            let lap = grey[(y - 1) * w + x] as f64
                + grey[(y + 1) * w + x] as f64
                + grey[y * w + x - 1] as f64
                + grey[y * w + x + 1] as f64
                - 4.0 * c;
            sum += lap;
            sum2 += lap * lap;
            n += 1.0;
        }
    }
    let mean = sum / n;
    let var = (sum2 / n - mean * mean).max(0.0);
    // Half-saturation constant chosen so a sharp 256 px face scores about 0.8 and a visibly
    // soft one under 0.3.
    var / (var + 120.0)
}

/// How good a photo is as the pick of its group: open eyes, focus, aesthetics, and the
/// photographer's own rating and flag when they have one.
fn quality(b: &Candidate) -> f64 {
    let mut s = 0.0;
    s += b.focus.unwrap_or(0.5) * 0.45;
    s += (b.aesthetics.unwrap_or(0.0) + 1.0) / 2.0 * 0.3;
    if !b.eyes_closed {
        s += 0.25;
    }
    s += b.rating as f64 * 0.1;
    s += match b.flag {
        1 => 1.0,
        -1 => -1.0,
        _ => 0.0,
    };
    s
}

struct Candidate {
    id: i64,
    t: Option<f64>,
    print: Option<Vec<f32>>,
    focus: Option<f64>,
    aesthetics: Option<f64>,
    eyes_closed: bool,
    rating: i64,
    flag: i64,
}

fn distance(a: &[f32], b: &[f32]) -> f64 {
    if a.len() != b.len() || a.is_empty() {
        return f64::INFINITY;
    }
    a.iter()
        .zip(b)
        .map(|(x, y)| {
            let d = (x - y) as f64;
            d * d
        })
        .sum::<f64>()
        .sqrt()
}

/// Seconds since 1970 of a local capture time "YYYY-MM-DDTHH:MM:SS[.fff]" (the zone doesn't matter for gaps).
pub(crate) fn capture_seconds(s: &str) -> Option<f64> {
    let b = s.as_bytes();
    if b.len() < 19 {
        return None;
    }
    let num = |r: std::ops::Range<usize>| s.get(r)?.parse::<i64>().ok();
    let (y, m, d) = (num(0..4)?, num(5..7)?, num(8..10)?);
    let (hh, mm, ss) = (num(11..13)?, num(14..16)?, num(17..19)?);
    let frac = if b.len() > 20 && b[19] == b'.' {
        let digits: String = s[20..].chars().take_while(char::is_ascii_digit).collect();
        format!("0.{digits}").parse::<f64>().unwrap_or(0.0)
    } else {
        0.0
    };
    let y2 = if m <= 2 { y - 1 } else { y };
    let era = y2.div_euclid(400);
    let yoe = y2 - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some((days * 86_400 + hh * 3600 + mm * 60 + ss) as f64 + frac)
}

fn print_to_blob(p: &[f32]) -> Vec<u8> {
    p.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn blob_to_print(b: &[u8]) -> Vec<f32> {
    b.as_chunks::<4>()
        .0
        .iter()
        .map(|c| f32::from_le_bytes(*c))
        .collect()
}

impl Catalog {
    /// Store (or replace) a photo's analysis.
    pub fn save_analysis(&mut self, image_id: i64, a: &Analysis) -> Result<()> {
        let mut detail = a.clone();
        let print = detail.feature_print.take();
        let labels: Vec<&str> = a.labels.iter().map(|l| l.name.as_str()).collect();
        self.conn.execute(
            "INSERT INTO analysis (image_id, version, analysed_at, faces, eyes_closed, focus, aesthetics,
                                   utility, horizon, labels, text, detail, featureprint)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
             ON CONFLICT (image_id) DO UPDATE SET
               version = excluded.version, analysed_at = excluded.analysed_at, faces = excluded.faces,
               eyes_closed = excluded.eyes_closed, focus = excluded.focus, aesthetics = excluded.aesthetics,
               utility = excluded.utility, horizon = excluded.horizon, labels = excluded.labels,
               text = excluded.text, detail = excluded.detail, featureprint = excluded.featureprint",
            params![
                image_id,
                a.version,
                time::now_ms(),
                a.faces.len() as i64,
                a.eyes_closed(),
                a.focus,
                a.aesthetics,
                a.utility,
                a.horizon,
                labels.join(" "),
                a.text,
                serde_json::to_string(&detail).map_err(|e| CatalogError::Invalid(e.to_string()))?,
                print.as_deref().map(print_to_blob),
            ],
        )?;
        Ok(())
    }

    /// A photo's analysis, without its feature print.
    pub fn analysis(&self, image_id: i64) -> Result<Option<Analysis>> {
        let detail: Option<String> = self
            .conn
            .query_row(
                "SELECT detail FROM analysis WHERE image_id = ?1",
                [image_id],
                |r| r.get(0),
            )
            .optional()?;
        detail
            .map(|d| serde_json::from_str(&d).map_err(|e| CatalogError::Invalid(e.to_string())))
            .transpose()
    }

    /// Up to `limit` photos with no analysis from analyser `version` (or newer), newest imports
    /// first, with what the analyser needs to open them.
    pub fn pending_analysis(&self, version: u32, limit: usize) -> Result<Vec<PendingPhoto>> {
        let mut stmt = self.conn.prepare(
            "SELECT i.id, r.path, fo.rel_path, f.name, i.orientation
             FROM images i JOIN files f ON f.id = i.file_id JOIN folders fo ON fo.id = f.folder_id
             JOIN roots r ON r.id = fo.root_id LEFT JOIN analysis a ON a.image_id = i.id
             WHERE a.image_id IS NULL OR a.version < ?1
             ORDER BY i.imported_at DESC, i.id DESC LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![version, limit as i64], |r| {
            let (root, rel, name): (String, String, String) = (r.get(1)?, r.get(2)?, r.get(3)?);
            Ok(PendingPhoto {
                id: r.get(0)?,
                path: crate::join_path(&root, &rel, &name),
                orientation: r.get::<_, i64>(4)? as u8,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn analysis_progress(&self, version: u32) -> Result<AnalysisProgress> {
        Ok(self.conn.query_row(
            "SELECT (SELECT COUNT(*) FROM analysis WHERE version >= ?1), (SELECT COUNT(*) FROM images)",
            [version],
            |r| {
                Ok(AnalysisProgress {
                    done: r.get(0)?,
                    total: r.get(1)?,
                })
            },
        )?)
    }

    /// Badges for the given photos (photos without analysis are left out).
    pub fn analysis_badges(&self, image_ids: &[i64]) -> Result<HashMap<i64, AnalysisBadges>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT faces, eyes_closed, focus, aesthetics, utility, best FROM analysis WHERE image_id = ?1",
        )?;
        let mut out = HashMap::new();
        for &id in image_ids {
            let row = stmt
                .query_row([id], |r| {
                    let focus: Option<f64> = r.get(2)?;
                    Ok(AnalysisBadges {
                        faces: r.get(0)?,
                        eyes_closed: r.get(1)?,
                        soft_focus: focus.is_some_and(|f| f < SOFT_FOCUS),
                        aesthetics: r.get(3)?,
                        utility: r.get(4)?,
                        best: r.get(5)?,
                    })
                })
                .optional()?;
            if let Some(b) = row {
                out.insert(id, b);
            }
        }
        Ok(out)
    }

    /// Find bursts and near-duplicates: neighbours in capture order that are at most
    /// `max_gap_seconds` apart and look alike. `scope` limits the search to some photos.
    /// Groups have two or more photos; each lists its best pick first.
    pub fn similar_groups(
        &self,
        scope: Option<&[i64]>,
        opts: GroupOptions,
    ) -> Result<Vec<SimilarGroup>> {
        let mut stmt = self.conn.prepare(
            "SELECT i.id, i.capture_time, a.featureprint, a.focus, a.aesthetics, a.eyes_closed, i.rating, i.flag
             FROM images i JOIN analysis a ON a.image_id = i.id
             WHERE a.featureprint IS NOT NULL AND i.capture_time IS NOT NULL
             ORDER BY i.capture_time, i.id",
        )?;
        let allowed: Option<std::collections::HashSet<i64>> =
            scope.map(|s| s.iter().copied().collect());
        let rows = stmt.query_map([], |r| {
            let t: Option<String> = r.get(1)?;
            let p: Option<Vec<u8>> = r.get(2)?;
            Ok(Candidate {
                id: r.get(0)?,
                t: t.as_deref().and_then(capture_seconds),
                print: p.as_deref().map(blob_to_print),
                focus: r.get(3)?,
                aesthetics: r.get(4)?,
                eyes_closed: r.get(5)?,
                rating: r.get(6)?,
                flag: r.get(7)?,
            })
        })?;
        let mut cands = Vec::new();
        for c in rows {
            let c = c?;
            if allowed.as_ref().is_none_or(|a| a.contains(&c.id)) {
                cands.push(c);
            }
        }
        let mut groups: Vec<Vec<Candidate>> = Vec::new();
        let mut current: Vec<Candidate> = Vec::new();
        for c in cands {
            let joins = current.last().is_some_and(|prev| {
                let gap = match (prev.t, c.t) {
                    (Some(a), Some(b)) => (b - a).abs(),
                    _ => f64::INFINITY,
                };
                let d = match (&prev.print, &c.print) {
                    (Some(a), Some(b)) => distance(a, b),
                    _ => f64::INFINITY,
                };
                gap <= opts.max_gap_seconds && d <= opts.max_distance
            });
            if !joins && !current.is_empty() {
                groups.push(std::mem::take(&mut current));
            }
            current.push(c);
        }
        if !current.is_empty() {
            groups.push(current);
        }
        Ok(groups
            .into_iter()
            .filter(|g| g.len() >= 2)
            .map(|g| {
                let span = match (g.first().and_then(|c| c.t), g.last().and_then(|c| c.t)) {
                    (Some(a), Some(b)) => b - a,
                    _ => 0.0,
                };
                let best = g
                    .iter()
                    .max_by(|a, b| quality(a).total_cmp(&quality(b)))
                    .map(|c| c.id)
                    .unwrap_or(g[0].id);
                let mut ids: Vec<i64> = g.iter().map(|c| c.id).collect();
                ids.retain(|&i| i != best);
                ids.insert(0, best);
                SimilarGroup {
                    image_ids: ids,
                    best,
                    span_seconds: span,
                }
            })
            .collect())
    }

    /// Mark the best pick of each group (and clear the mark on the rest of the group).
    pub fn mark_best(&mut self, groups: &[SimilarGroup]) -> Result<()> {
        let tx = self.conn.transaction()?;
        for g in groups {
            for &id in &g.image_ids {
                tx.execute(
                    "UPDATE analysis SET best = ?2 WHERE image_id = ?1",
                    params![id, id == g.best],
                )?;
            }
        }
        tx.commit()?;
        Ok(())
    }

    /// Stack each group, best pick on top. Returns the new stack ids.
    pub fn stack_groups(&mut self, groups: &[SimilarGroup]) -> Result<Vec<i64>> {
        self.mark_best(groups)?;
        groups.iter().map(|g| self.stack(&g.image_ids)).collect()
    }
}

/// Proposed exposure and white balance for one photo of a set, to match the reference.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchProposal {
    pub image_id: i64,
    /// "faces" when faces were matched, "photo" for the whole frame.
    pub matched: &'static str,
    pub exposure_from: f32,
    pub exposure: f32,
    pub temperature_from: f32,
    pub temperature: f32,
    pub tint_from: f32,
    pub tint: f32,
    /// What's left after matching (0 = exact); large values mean the photos are too different.
    pub residual: f32,
}

impl Catalog {
    fn match_frame(&self, id: i64) -> Result<(pe_raw::RawFrame, crate::Settings, Vec<Region>)> {
        self.match_frame_sized(id, 256)
    }

    fn match_frame_sized(
        &self,
        id: i64,
        long_edge: usize,
    ) -> Result<(pe_raw::RawFrame, crate::Settings, Vec<Region>)> {
        let img = self
            .image(id)?
            .ok_or_else(|| CatalogError::Invalid(format!("no photo {id}")))?;
        let frame = pe_raw::decode_file(std::path::Path::new(&img.path))
            .map_err(|e| CatalogError::Invalid(format!("{}: {e}", img.name)))?;
        let frame = pe_pipeline::prepare_preview(&frame, long_edge);
        let settings = self.render_settings(id)?;
        let faces = self
            .analysis(id)?
            .map(|a| {
                a.faces
                    .iter()
                    .map(|f| Region {
                        x: f.x as f32,
                        y: f.y as f32,
                        w: f.w as f32,
                        h: f.h as f32,
                    })
                    .collect()
            })
            .unwrap_or_default();
        Ok((frame, settings, faces))
    }

    /// Exposure and white balance that make each target look like the reference: over the faces when
    /// `faces` is set and both photos have some, else over the whole photo. Nothing is applied;
    /// photos that can't be matched (unreadable, nearly all clipped) are left out.
    pub fn match_proposals(
        &self,
        reference: i64,
        targets: &[i64],
        faces: bool,
    ) -> Result<Vec<MatchProposal>> {
        use pe_pipeline::matching::{match_look, measure};
        let (rf, rs, r_faces) = self.match_frame(reference)?;
        let use_faces = faces && !r_faces.is_empty();
        let regions: &[Region] = if use_faces { &r_faces } else { &[] };
        let look = measure(&rf, &rs, regions)
            .map_err(|e| CatalogError::Invalid(e.to_string()))?
            .ok_or_else(|| {
                CatalogError::Invalid("the reference has too little usable detail to match".into())
            })?;
        // Decode one at a time on this thread (the catalog connection isn't shared), then match.
        let mut out = Vec::new();
        for &id in targets.iter().filter(|&&t| t != reference) {
            let Ok((frame, s, t_faces)) = self.match_frame(id) else {
                continue;
            };
            let by_faces = use_faces && !t_faces.is_empty();
            let regs: &[Region] = if by_faces { &t_faces } else { &[] };
            let Ok(Some(m)) = match_look(&frame, &s, regs, look) else {
                continue;
            };
            let (t0, tint0) = pe_pipeline::matching::current_wb(&frame, &s);
            out.push(MatchProposal {
                image_id: id,
                matched: if by_faces { "faces" } else { "photo" },
                exposure_from: s.exposure,
                exposure: m.exposure,
                temperature_from: t0,
                temperature: m.temperature,
                tint_from: tint0,
                tint: m.tint,
                residual: m.residual,
            });
        }
        Ok(out)
    }
}

/// Names in the library, for turning a description into rules (keywords as names, cameras,
/// lenses, collections, analysis scene labels by frequency). Capped so a prompt stays small.
#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleVocabulary {
    pub keywords: Vec<String>,
    pub cameras: Vec<String>,
    pub lenses: Vec<String>,
    pub collections: Vec<(i64, String)>,
    pub subjects: Vec<String>,
}

impl Catalog {
    pub fn rule_vocabulary(&self) -> Result<RuleVocabulary> {
        let strings = |sql: &str| -> Result<Vec<String>> {
            let mut st = self.conn.prepare(sql)?;
            let v = st.query_map([], |r| r.get::<_, String>(0))?;
            Ok(v.collect::<rusqlite::Result<_>>()?)
        };
        let mut subjects: HashMap<String, usize> = HashMap::new();
        for labels in strings("SELECT labels FROM analysis WHERE labels <> ''")? {
            for l in labels.split(' ') {
                *subjects.entry(l.to_string()).or_default() += 1;
            }
        }
        let mut subjects: Vec<(String, usize)> = subjects.into_iter().collect();
        subjects.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        Ok(RuleVocabulary {
            keywords: self.keywords()?.into_iter().map(|k| k.name).take(300).collect(),
            cameras: strings(
                "SELECT DISTINCT TRIM(COALESCE(camera_make, '') || ' ' || COALESCE(camera_model, ''))
                 FROM images WHERE camera_model IS NOT NULL LIMIT 50",
            )?,
            lenses: strings("SELECT DISTINCT lens FROM images WHERE lens IS NOT NULL LIMIT 80")?,
            collections: self
                .collections()?
                .into_iter()
                .filter(|c| c.kind != crate::CollectionKind::Set)
                .map(|c| (c.id, c.name))
                .take(100)
                .collect(),
            subjects: subjects.into_iter().take(120).map(|(s, _)| s).collect(),
        })
    }

    /// Validate rules given as JSON and count the photos they match.
    pub fn check_rules(&self, rules: &serde_json::Value) -> Result<(crate::RuleSet, usize)> {
        let set: crate::RuleSet = serde_json::from_value(rules.clone())
            .map_err(|e| CatalogError::Invalid(format!("rules: {e}")))?;
        let n = self
            .images(&crate::Query {
                rules: Some(set.clone()),
                ..Default::default()
            })?
            .len();
        Ok((set, n))
    }
}

/// One accepted match proposal.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchApply {
    pub image_id: i64,
    pub exposure: f32,
    pub temperature: f32,
    pub tint: f32,
}

/// An analysis operation as JSON, for the app and the command line, e.g.
/// `{"command": "pending", "version": 1, "limit": 50}`.
#[derive(Debug, Clone, Deserialize)]
#[serde(
    tag = "command",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum AnalysisCommand {
    Save {
        image_id: i64,
        analysis: Analysis,
    },
    Get {
        image_id: i64,
    },
    Pending {
        version: u32,
        #[serde(default = "default_limit")]
        limit: usize,
    },
    Progress {
        version: u32,
    },
    Badges {
        image_ids: Vec<i64>,
    },
    SimilarGroups {
        #[serde(default)]
        image_ids: Option<Vec<i64>>,
        #[serde(default)]
        options: GroupOptions,
    },
    StackGroups {
        groups: Vec<Vec<i64>>,
    },
    /// Forget every analysis so the photos are analysed again (best-pick marks go too).
    Reset,
    /// Suggested straighten angle (and vertical perspective for mode "vertical"), or null.
    Perspective {
        image_id: i64,
        mode: pe_pipeline::perspective::PerspectiveMode,
    },
    /// Learn my style: slider proposals from the photographer's own edits.
    PredictStyle {
        image_id: i64,
        #[serde(default)]
        as_shot_temperature: Option<f32>,
        #[serde(default)]
        as_shot_tint: Option<f32>,
    },
    /// Up to three crop suggestions from the analysis saliency box.
    SuggestCrops {
        image_id: i64,
    },
    /// Raster mask components in a photo's settings that were made for another photo (fitted presets).
    ForeignRasters {
        image_id: i64,
    },
    /// Apply match proposals: set only exposure and a custom white balance, one history step per photo.
    ApplyMatch {
        proposals: Vec<MatchApply>,
        label: String,
    },
    /// Exposure and white balance proposals to match `targets` to `reference` (see
    /// [`Catalog::match_proposals`]).
    Match {
        reference: i64,
        targets: Vec<i64>,
        #[serde(default)]
        faces: bool,
    },
}

fn default_limit() -> usize {
    50
}

impl Catalog {
    pub fn analysis_execute(&mut self, cmd: &AnalysisCommand) -> Result<serde_json::Value> {
        use serde_json::json;
        let to = |v: serde_json::Result<serde_json::Value>| {
            v.map_err(|e| CatalogError::Invalid(e.to_string()))
        };
        Ok(match cmd {
            AnalysisCommand::Save { image_id, analysis } => {
                self.save_analysis(*image_id, analysis)?;
                json!({ "ok": true })
            }
            AnalysisCommand::Get { image_id } => {
                to(serde_json::to_value(self.analysis(*image_id)?))?
            }
            AnalysisCommand::Pending { version, limit } => to(serde_json::to_value(
                self.pending_analysis(*version, *limit)?,
            ))?,
            AnalysisCommand::Progress { version } => {
                to(serde_json::to_value(self.analysis_progress(*version)?))?
            }
            AnalysisCommand::Badges { image_ids } => {
                let m = self.analysis_badges(image_ids)?;
                let m: HashMap<String, AnalysisBadges> =
                    m.into_iter().map(|(k, v)| (k.to_string(), v)).collect();
                to(serde_json::to_value(m))?
            }
            AnalysisCommand::SimilarGroups { image_ids, options } => to(serde_json::to_value(
                self.similar_groups(image_ids.as_deref(), *options)?,
            ))?,
            AnalysisCommand::Match {
                reference,
                targets,
                faces,
            } => to(serde_json::to_value(
                self.match_proposals(*reference, targets, *faces)?,
            ))?,
            AnalysisCommand::ApplyMatch { proposals, label } => {
                let edits: Vec<(i64, crate::develop::SettingsEdit)> = proposals
                    .iter()
                    .map(|p| {
                        let p = *p;
                        let f: crate::develop::SettingsEdit = Box::new(move |s| {
                            s.exposure = p.exposure.clamp(-5.0, 5.0);
                            s.white_balance = pe_pipeline::settings::WhiteBalance::Custom {
                                temperature: p.temperature,
                                tint: p.tint,
                            };
                        });
                        (p.image_id, f)
                    })
                    .collect();
                self.develop_update(&edits, label)?;
                json!({ "ok": true })
            }
            AnalysisCommand::Perspective { image_id, mode } => {
                let (frame, settings, _) = self.match_frame_sized(*image_id, 512)?;
                to(serde_json::to_value(
                    pe_pipeline::perspective::suggest_perspective(&frame, &settings, *mode)
                        .map_err(|e| CatalogError::Invalid(e.to_string()))?,
                ))?
            }
            AnalysisCommand::PredictStyle {
                image_id,
                as_shot_temperature,
                as_shot_tint,
            } => to(serde_json::to_value(self.predict_style(
                *image_id,
                as_shot_temperature.zip(*as_shot_tint),
            )?))?,
            AnalysisCommand::SuggestCrops { image_id } => {
                let img = self
                    .image(*image_id)?
                    .ok_or_else(|| CatalogError::Invalid(format!("no photo {image_id}")))?;
                let (frame, settings, _) = self.match_frame_sized(*image_id, 256)?;
                let probe = pe_pipeline::render_display(
                    &frame,
                    &crate::Settings {
                        crop: Default::default(),
                        ..settings
                    },
                )
                .map_err(|e| CatalogError::Invalid(e.to_string()))?;
                let _ = img;
                let aspect = probe.width as f32 / probe.height.max(1) as f32;
                let salient = self
                    .analysis(*image_id)?
                    .and_then(|a| a.saliency)
                    .map(|s| s.map(|v| v as f32));
                to(serde_json::to_value(
                    pe_pipeline::perspective::suggest_crops(aspect, salient),
                ))?
            }
            AnalysisCommand::ForeignRasters { image_id } => {
                let v: Vec<serde_json::Value> = self
                    .foreign_rasters(*image_id)?
                    .into_iter()
                    .map(|(id, label)| json!({"rasterId": id, "label": label}))
                    .collect();
                json!(v)
            }
            AnalysisCommand::Reset => {
                let n = self.conn.execute("DELETE FROM analysis", [])?;
                json!({ "removed": n })
            }
            AnalysisCommand::StackGroups { groups } => {
                // The caller passes groups best first, as `similarGroups` returned them.
                let gs: Vec<SimilarGroup> = groups
                    .iter()
                    .filter(|g| g.len() >= 2)
                    .map(|g| SimilarGroup {
                        image_ids: g.clone(),
                        best: g[0],
                        span_seconds: 0.0,
                    })
                    .collect();
                json!({ "stacks": self.stack_groups(&gs)? })
            }
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn focus_prefers_detail() {
        let w = 64;
        let flat = vec![128u8; w * w];
        let checker: Vec<u8> = (0..w * w)
            .map(|i| if (i % w + i / w) % 2 == 0 { 30 } else { 220 })
            .collect();
        assert!(focus_measure(&flat, w, w) < 0.01);
        assert!(focus_measure(&checker, w, w) > 0.9);
    }

    #[test]
    fn capture_time_parses() {
        let a = capture_seconds("2024-03-01T10:00:00").unwrap();
        let b = capture_seconds("2024-03-01T10:00:02.5").unwrap();
        assert!((b - a - 2.5).abs() < 1e-9);
        let c = capture_seconds("2024-02-29T23:59:59").unwrap();
        assert!((a - c - 36_001.0).abs() < 1e-9);
        assert_eq!(capture_seconds("2024"), None);
    }

    use crate::{ImportOptions, Query, RuleSet};

    fn library(n: u8) -> (tempfile::TempDir, Catalog, Vec<i64>) {
        let t = tempfile::tempdir().unwrap();
        let src = t.path().join("p");
        std::fs::create_dir_all(&src).unwrap();
        for i in 0..n {
            image::RgbImage::from_pixel(32, 24, image::Rgb([i * 20, 90, 160]))
                .save(src.join(format!("IMG_{i:02}.jpg")))
                .unwrap();
        }
        let mut cat = Catalog::create(&t.path().join("lib.pecat")).unwrap();
        cat.import(&[src], &ImportOptions::default(), &mut |_| {})
            .unwrap();
        let mut ids: Vec<i64> = cat
            .images(&Query::default())
            .unwrap()
            .iter()
            .map(|i| i.id)
            .collect();
        ids.sort();
        (t, cat, ids)
    }

    fn print(v: &[f32]) -> Option<Vec<f32>> {
        let n = v.iter().map(|x| x * x).sum::<f32>().sqrt();
        Some(v.iter().map(|x| x / n).collect())
    }

    fn matching(cat: &Catalog, json: &str) -> Vec<i64> {
        let rules: RuleSet = serde_json::from_str(json).unwrap();
        let mut v: Vec<i64> = cat
            .images(&Query {
                rules: Some(rules),
                ..Default::default()
            })
            .unwrap()
            .iter()
            .map(|i| i.id)
            .collect();
        v.sort();
        v
    }

    /// Two bursts and a lone photo; the middle frame of the first burst is the sharpest with eyes open.
    fn analysed() -> (tempfile::TempDir, Catalog, Vec<i64>) {
        let (t, mut cat, ids) = library(6);
        let times = [
            "2024-05-01T10:00:00",
            "2024-05-01T10:00:01",
            "2024-05-01T10:00:02.5",
            "2024-05-01T10:01:00",
            "2024-05-01T10:01:01",
            "2024-05-01T10:05:00",
        ];
        for (id, t) in ids.iter().zip(times) {
            cat.conn
                .execute(
                    "UPDATE images SET capture_time = ?2 WHERE id = ?1",
                    params![id, t],
                )
                .unwrap();
        }
        let prints = [
            [1.0, 0.0, 0.0],
            [0.98, 0.1, 0.0],
            [0.97, 0.12, 0.05],
            [0.0, 1.0, 0.0],
            [0.05, 0.99, 0.0],
            [0.0, 0.0, 1.0],
        ];
        let face = |open: f64| Face {
            x: 0.4,
            y: 0.3,
            w: 0.2,
            h: 0.2,
            eyes_open: Some(open),
            focus: None,
        };
        for (i, id) in ids.iter().enumerate() {
            let a = Analysis {
                version: 1,
                faces: if i < 3 {
                    vec![face(if i == 0 { 0.1 } else { 0.8 })]
                } else {
                    vec![]
                },
                focus: Some([0.4, 0.9, 0.5, 0.2, 0.7, 0.8][i]),
                aesthetics: Some(0.1),
                labels: vec![Label {
                    name: if i < 3 { "dog".into() } else { "beach".into() },
                    confidence: 0.9,
                }],
                text: (i == 5).then(|| "Platform 9".into()),
                feature_print: print(&prints[i]),
                ..Default::default()
            };
            cat.save_analysis(*id, &a).unwrap();
        }
        (t, cat, ids)
    }

    #[test]
    fn save_get_pending_progress() {
        let (_t, mut cat, ids) = analysed();
        let a = cat.analysis(ids[0]).unwrap().unwrap();
        assert!(a.eyes_closed());
        assert_eq!(a.feature_print, None, "prints stay out of the JSON");
        assert!(cat.pending_analysis(1, 50).unwrap().is_empty());
        let pending = cat.pending_analysis(2, 3).unwrap();
        assert_eq!(pending.len(), 3);
        assert!(pending[0].path.ends_with(".jpg"));
        let p = cat.analysis_progress(1).unwrap();
        assert_eq!((p.done, p.total), (6, 6));
        // Saving again replaces the row.
        cat.save_analysis(
            ids[0],
            &Analysis {
                version: 2,
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(cat.analysis_progress(2).unwrap().done, 1);
        let r = cat
            .analysis_execute(&serde_json::from_str(r#"{"command":"reset"}"#).unwrap())
            .unwrap();
        assert_eq!(r["removed"], 6);
        assert_eq!(cat.analysis_progress(1).unwrap().done, 0);
    }

    #[test]
    fn groups_bursts_and_picks_the_best() {
        let (_t, mut cat, ids) = analysed();
        let g = cat.similar_groups(None, GroupOptions::default()).unwrap();
        assert_eq!(g.len(), 2);
        assert_eq!(g[0].image_ids, vec![ids[1], ids[0], ids[2]]);
        assert_eq!(g[0].best, ids[1]);
        assert!((g[0].span_seconds - 2.5).abs() < 1e-9);
        assert_eq!(g[1].best, ids[4]);
        // A tighter time window splits the first burst.
        let tight = cat
            .similar_groups(
                None,
                GroupOptions {
                    max_gap_seconds: 1.2,
                    max_distance: 0.6,
                },
            )
            .unwrap();
        assert_eq!(tight[0].image_ids.len(), 2);
        // Scope limits the search.
        let scoped = cat
            .similar_groups(Some(&ids[3..]), GroupOptions::default())
            .unwrap();
        assert_eq!(scoped.len(), 1);
        // The photographer's pick wins over the scores.
        cat.set_flag(&[ids[2]], crate::Flag::Picked).unwrap();
        let g = cat.similar_groups(None, GroupOptions::default()).unwrap();
        assert_eq!(g[0].best, ids[2]);

        let stacks = cat.stack_groups(&g).unwrap();
        assert_eq!(stacks.len(), 2);
        let top = cat.image(ids[2]).unwrap().unwrap();
        assert_eq!(top.stack_position, Some(0));
        assert!(top.analysis.unwrap().best);
        assert_eq!(
            matching(
                &cat,
                r#"{"rules":[{"field":"bestPick","op":"is","value":true}]}"#
            ),
            vec![ids[2], ids[4]]
        );
    }

    #[test]
    fn rules_and_badges() {
        let (_t, cat, ids) = analysed();
        let q = |j: &str| matching(&cat, j);
        assert_eq!(
            q(r#"{"rules":[{"field":"eyesClosed","op":"is","value":true}]}"#),
            vec![ids[0]]
        );
        assert_eq!(
            q(r#"{"rules":[{"field":"softFocus","op":"is","value":true}]}"#),
            vec![ids[3]]
        );
        assert_eq!(
            q(r#"{"rules":[{"field":"faces","op":"ge","value":1}]}"#),
            ids[..3].to_vec()
        );
        assert_eq!(
            q(r#"{"rules":[{"field":"subject","op":"contains","value":"beach"}]}"#),
            ids[3..].to_vec()
        );
        assert_eq!(
            q(r#"{"rules":[{"field":"photoText","op":"contains","value":"platform"}]}"#),
            vec![ids[5]]
        );
        assert_eq!(
            q(r#"{"rules":[{"field":"analysed","op":"is","value":false}]}"#),
            Vec::<i64>::new()
        );
        // Plain search finds labels and recognised text too.
        let found: Vec<i64> = cat
            .images(&Query {
                text: Some("dog".into()),
                ..Default::default()
            })
            .unwrap()
            .iter()
            .map(|i| i.id)
            .collect();
        assert_eq!(found.len(), 3);
        let row = cat.image(ids[0]).unwrap().unwrap();
        let b = row.analysis.unwrap();
        assert!(b.eyes_closed && !b.soft_focus && b.faces == 1);
        assert_eq!(cat.analysis_badges(&ids).unwrap().len(), 6);
    }
}
