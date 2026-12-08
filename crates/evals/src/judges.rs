//! LLM judges for what code checks can't see, validated against human labels (evals/judges/README.md).
//!
//! Three judges, one failure mode each, binary Pass/Fail with the critique written first:
//! - `match`: does the edited result do what was asked (direction, visible, no harm elsewhere)?
//! - `pins`:  is a note's pin on the thing the note names?
//! - `coach`: is the coach's observation true of the photo?
//!
//! The flow follows the evals method in the `validate-evaluator` skill: items are built from saved
//! answers (plus deliberate fails, marked), labelled by hand (`evals/review/label.py`), split into
//! train (few-shot source) / dev (iterate) / test (measure once), and the judge's agreement with the
//! labels is reported as TPR and TNR with confidence intervals. Aggregate pass rates are corrected
//! for the judge's known errors (Rogan–Gladen) with a bootstrap interval.

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};

use anyhow::{bail, Context};
use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::cases::{self, PhotoCase, Suite};

pub const JUDGES: [&str; 3] = ["match", "pins", "coach"];
/// Longest side of the images the judge (and the labeller) sees.
const SIDE: u32 = 768;
/// Thinking effort for the judge (part of the cache key).
const EFFORT: &str = "low";

// ---------------------------------------------------------------------------------------------
// Items

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub id: String,
    pub judge: String,
    /// The eval case the answer came from, and its photo.
    pub case: String,
    pub photo: String,
    /// The requests in order (match), the note (pins) or the observation (coach).
    #[serde(default)]
    pub request: Vec<String>,
    #[serde(default)]
    pub text: String,
    #[serde(default)]
    pub section: String,
    /// Image files in evals/judges/img, in the order the judge sees them.
    pub images: Vec<String>,
    /// How a deliberate fail was made (never shown to the labeller); None for real answers.
    #[serde(default)]
    pub synthetic: Option<String>,
    /// Where the answer came from (run folder), for tracing back.
    #[serde(default)]
    pub source: String,
    /// Set on items added after the first set (`b2`, …): a fresh, unseen test batch.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub batch: Option<String>,
}

/// A tiny deterministic generator (no dependency, same sequence on every machine).
pub struct Lcg(u64);
impl Lcg {
    pub fn new(seed: u64) -> Self {
        Lcg(seed
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407))
    }
    pub fn next_u64(&mut self) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    pub fn below(&mut self, n: usize) -> usize {
        (self.next_u64() % n.max(1) as u64) as usize
    }
    pub fn unit(&mut self) -> f64 {
        (self.next_u64() as f64) / ((1u64 << 31) as f64)
    }
    pub fn shuffle<T>(&mut self, v: &mut [T]) {
        for i in (1..v.len()).rev() {
            let j = self.below(i + 1);
            v.swap(i, j);
        }
    }
}

struct Saved {
    suite: Suite,
    case: String,
    answer: Value,
    failed_code: bool,
    source: String,
}

/// Every distinct scored answer in the local runs (oldest first).
fn saved_answers(runs: &Path) -> anyhow::Result<Vec<Saved>> {
    let mut dirs: Vec<PathBuf> = std::fs::read_dir(runs)
        .with_context(|| format!("no runs in {}", runs.display()))?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.join("traces.jsonl").exists())
        .collect();
    dirs.sort();
    let mut seen = std::collections::HashSet::new();
    let mut out = vec![];
    for d in dirs {
        for line in std::fs::read_to_string(d.join("traces.jsonl"))?.lines() {
            let Ok(t) = serde_json::from_str::<Value>(line) else {
                continue;
            };
            if t["status"] != "Scored" {
                continue;
            }
            let Some(suite) = t["suite"]
                .as_str()
                .and_then(Suite::parse)
                .and_then(|s| s.first().copied())
            else {
                continue;
            };
            if suite == Suite::Collections {
                continue;
            }
            let id = t["id"].as_str().unwrap_or("").to_string();
            if !seen.insert((id.clone(), serde_json::to_string(&t["answer"])?)) {
                continue;
            }
            out.push(Saved {
                suite,
                case: id,
                answer: t["answer"].clone(),
                failed_code: t["passed"] == false,
                source: d.file_name().unwrap_or_default().to_string_lossy().into(),
            });
        }
    }
    Ok(out)
}

/// Pick up to `n` from `pool` (indices), at most `per_case` per case, in shuffled order.
fn pick(
    pool: &[usize],
    saved: &[Saved],
    n: usize,
    per_case: usize,
    rng: &mut Lcg,
    taken: &mut Vec<usize>,
) -> Vec<usize> {
    let mut order = pool.to_vec();
    rng.shuffle(&mut order);
    let mut count: HashMap<String, usize> = HashMap::new();
    for &i in taken.iter() {
        *count.entry(saved[i].case.clone()).or_default() += 1;
    }
    let mut out = vec![];
    for i in order {
        if out.len() == n {
            break;
        }
        if taken.contains(&i) {
            continue;
        }
        let c = count.entry(saved[i].case.clone()).or_default();
        if *c >= per_case {
            continue;
        }
        *c += 1;
        out.push(i);
        taken.push(i);
    }
    out
}

fn resize(jpeg: &[u8]) -> anyhow::Result<image::RgbImage> {
    let img = image::load_from_memory_with_format(jpeg, image::ImageFormat::Jpeg)?.to_rgb8();
    let (w, h) = (img.width(), img.height());
    let s = SIDE as f32 / w.max(h) as f32;
    if s >= 1.0 {
        return Ok(img);
    }
    Ok(image::imageops::resize(
        &img,
        (w as f32 * s).round() as u32,
        (h as f32 * s).round() as u32,
        image::imageops::FilterType::Triangle,
    ))
}

fn save(img: &image::RgbImage, path: &Path) -> anyhow::Result<()> {
    let mut out = std::io::Cursor::new(Vec::new());
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 85).encode_image(img)?;
    std::fs::write(path, out.into_inner())?;
    Ok(())
}

/// An amber box (2 px, with a dark edge so it reads on light photos), in 0–1 coordinates.
fn draw_box(img: &mut image::RgbImage, b: [f32; 4]) {
    draw_box_colour(img, b, [255, 138, 43]);
}

fn draw_box_colour(img: &mut image::RgbImage, b: [f32; 4], colour: [u8; 3]) {
    let (w, h) = (img.width() as i32, img.height() as i32);
    let (x0, y0, x1, y1) = (
        (b[0] * w as f32) as i32,
        (b[1] * h as f32) as i32,
        (b[2] * w as f32) as i32,
        (b[3] * h as f32) as i32,
    );
    let mut put = |x: i32, y: i32, c: [u8; 3]| {
        if x >= 0 && y >= 0 && x < w && y < h {
            img.put_pixel(x as u32, y as u32, image::Rgb(c));
        }
    };
    for (t, c) in [(-1, [0, 0, 0]), (0, colour), (1, colour), (2, [0, 0, 0])] {
        for x in x0..=x1 {
            put(x, y0 + t, c);
            put(x, y1 - t, c);
        }
        for y in y0..=y1 {
            put(x0 + t, y, c);
            put(x1 - t, y, c);
        }
    }
}

/// An amber ring with a dark edge around a point (0–1), the pin as the judge sees it.
fn draw_ring(img: &mut image::RgbImage, x: f32, y: f32) {
    let (w, h) = (img.width() as f32, img.height() as f32);
    let (cx, cy) = (x * w, y * h);
    let r = w.max(h) * 0.035;
    for py in (cy - r - 4.0).max(0.0) as u32..((cy + r + 4.0).min(h - 1.0)) as u32 {
        for px in (cx - r - 4.0).max(0.0) as u32..((cx + r + 4.0).min(w - 1.0)) as u32 {
            let d = ((px as f32 - cx).powi(2) + (py as f32 - cy).powi(2)).sqrt();
            if (d - r).abs() <= 1.6 {
                img.put_pixel(px, py, image::Rgb([255, 138, 43]));
            } else if (d - r).abs() <= 3.0 {
                img.put_pixel(px, py, image::Rgb([0, 0, 0]));
            }
        }
    }
}

fn changes_of(turn: &Value) -> Vec<Value> {
    turn["changes"].as_array().cloned().unwrap_or_default()
}

/// A deliberate fail for `match`: the biggest change reversed, or every change cut to 15%.
fn spoil_match(answer: &Value, flip: bool) -> Option<(Value, String)> {
    let mut a = answer.clone();
    let last = a.as_array_mut()?.last_mut()?;
    let mut ch = changes_of(last);
    if ch.is_empty() {
        return None;
    }

    let how = if flip {
        // The change with the largest step relative to its range proxy (|to − from| / max(|from|,|to|,1)).
        let k = (0..ch.len()).max_by(|&i, &j| {
            let s = |c: &Value| {
                let (f, t) = (
                    c["from"].as_f64().unwrap_or(0.0),
                    c["to"].as_f64().unwrap_or(0.0),
                );
                (t - f).abs() / f.abs().max(t.abs()).max(1.0)
            };
            s(&ch[i]).total_cmp(&s(&ch[j]))
        })?;
        let (f, t) = (ch[k]["from"].as_f64()?, ch[k]["to"].as_f64()?);
        ch[k]["to"] = json!(f - (t - f));
        format!("flip:{}", ch[k]["key"].as_str().unwrap_or(""))
    } else {
        for c in ch.iter_mut() {
            let (f, t) = (
                c["from"].as_f64().unwrap_or(0.0),
                c["to"].as_f64().unwrap_or(0.0),
            );
            c["to"] = json!(f + (t - f) * 0.15);
        }
        "scale:0.15".into()
    };
    last["changes"] = Value::Array(ch);
    Some((a, how))
}

/// Build the items to label for all three judges into `out` (items.jsonl per judge, images in img/).
/// Deterministic for a given seed and set of runs. Returns (judge, real, deliberate) counts.
pub fn build_items(
    cases_dir: &Path,
    raw_dir: &Path,
    runs: &Path,
    out: &Path,
    model: &str,
    seed: u64,
) -> anyhow::Result<Vec<(String, usize, usize)>> {
    let saved = saved_answers(runs)?;
    let mut all: HashMap<String, PhotoCase> = HashMap::new();
    for s in [Suite::Describe, Suite::Selection, Suite::Coach] {
        for c in cases::photo_cases(cases_dir, s)? {
            all.insert(c.id.clone(), c);
        }
    }
    let usable: Vec<usize> = (0..saved.len())
        .filter(|&i| all.contains_key(&saved[i].case))
        .collect();
    let img_dir = out.join("img");
    std::fs::create_dir_all(&img_dir)?;
    let mut rng = Lcg::new(seed);
    let mut frames: HashMap<String, pe_raw::RawFrame> = HashMap::new();
    let mut frame = |photo: &str| -> anyhow::Result<pe_raw::RawFrame> {
        if !frames.contains_key(photo) {
            frames.insert(photo.into(), pe_raw::decode_file(raw_dir.join(photo))?);
        }
        Ok(frames[photo].clone())
    };
    let mut counts = vec![];

    // ---- match: real answers (all code-check failures first, up to 10), then deliberate fails.
    {
        let edits: Vec<usize> = usable
            .iter()
            .copied()
            .filter(|&i| saved[i].suite != Suite::Coach)
            .collect();
        let failed: Vec<usize> = edits
            .iter()
            .copied()
            .filter(|&i| saved[i].failed_code)
            .collect();
        let mut taken = vec![];
        let mut real = pick(&failed, &saved, 10, 2, &mut rng, &mut taken);
        let more = 34 - real.len();
        real.extend(pick(&edits, &saved, more, 2, &mut rng, &mut taken));
        let spoil_from = pick(&edits, &saved, 30, 3, &mut rng, &mut taken);
        let mut rows: Vec<(usize, Value, Option<String>)> = real
            .iter()
            .map(|&i| (i, saved[i].answer.clone(), None))
            .collect();
        let mut spoiled = 0;
        for &i in &spoil_from {
            if spoiled == 16 {
                break;
            }
            if let Some((a, how)) = spoil_match(&saved[i].answer, spoiled % 2 == 0) {
                spoiled += 1;
                rows.push((i, a, Some(how)));
            }
        }
        rng.shuffle(&mut rows);
        let mut items = vec![];
        for (k, (i, answer, synthetic)) in rows.into_iter().enumerate() {
            let case = &all[&saved[i].case];
            let id = format!("m-{:03}", k + 1);
            let f = frame(&case.photo)?;
            let (before, after) = crate::render_pair(&f, case, &answer, model, true)?;
            let (mut b, mut a) = (resize(&before)?, resize(&after)?);
            let mut legend = vec![];
            if let Some(s) = &case.selection {
                draw_box(&mut b, s.bounds);
                draw_box(&mut a, s.bounds);
                legend.push("The amber box is the area the person selected.");
            }
            if let Some(c) = crate::last_answer(&answer)
                .and_then(|l| serde_json::from_value::<pe_assist::Rect>(l["crop"].clone()).ok())
            {
                draw_box_colour(&mut a, [c.left, c.top, c.right, c.bottom], [255, 255, 255]);
                legend
                    .push("The white box on AFTER is the new crop (the photo is shown uncropped).");
            }
            save(&b, &img_dir.join(format!("{id}-before.jpg")))?;
            save(&a, &img_dir.join(format!("{id}-after.jpg")))?;
            items.push(Item {
                id: id.clone(),
                judge: "match".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: case.turns.clone(),
                text: legend.join(" "),
                section: String::new(),
                images: vec![format!("{id}-before.jpg"), format!("{id}-after.jpg")],
                synthetic,
                source: saved[i].source.clone(),
                batch: None,
            });
        }
        counts.push(write_items(out, "match", &items)?);
    }

    // ---- pins: one item per note with a point, on the after image; deliberate fails move the pin.
    {
        let mut notes: Vec<(usize, String, f32, f32)> = vec![];
        for &i in &usable {
            if saved[i].suite == Suite::Coach {
                continue;
            }
            let Some(last) = crate::last_answer(&saved[i].answer) else {
                continue;
            };
            for n in last["notes"].as_array().into_iter().flatten() {
                let (Some(x), Some(y), Some(t)) = (
                    n["point"]["x"].as_f64(),
                    n["point"]["y"].as_f64(),
                    n["text"].as_str(),
                ) else {
                    continue;
                };
                notes.push((i, t.to_string(), x as f32, y as f32));
            }
        }
        let mut order: Vec<usize> = (0..notes.len()).collect();
        rng.shuffle(&mut order);
        let mut per_case: HashMap<String, usize> = HashMap::new();
        let mut rows: Vec<(usize, Option<String>)> = vec![];
        let (mut real, mut fake) = (0, 0);
        for k in order {
            let c = per_case.entry(saved[notes[k].0].case.clone()).or_default();
            if *c >= 2 {
                continue;
            }
            if real < 34 {
                rows.push((k, None));
                real += 1;
            } else if fake < 16 {
                rows.push((k, Some("moved".into())));
                fake += 1;
            } else {
                break;
            }
            *c += 1;
        }
        rng.shuffle(&mut rows);
        let mut items = vec![];
        for (k, (ni, synthetic)) in rows.into_iter().enumerate() {
            let (i, text, mut x, mut y) = notes[ni].clone();
            if synthetic.is_some() {
                // Far from where it was: the opposite side of the frame, kept off the very edge.
                x = (1.0 - x).clamp(0.08, 0.92);
                y = (1.0 - y).clamp(0.08, 0.92);
                if ((x - notes[ni].2).powi(2) + (y - notes[ni].3).powi(2)).sqrt() < 0.3 {
                    x = (x + 0.45) % 1.0;
                }
            }
            let case = &all[&saved[i].case];
            let id = format!("p-{:03}", k + 1);
            let f = frame(&case.photo)?;
            let (_, after) = crate::render_pair(&f, case, &saved[i].answer, model, true)?;
            let mut a = resize(&after)?;
            draw_ring(&mut a, x, y);
            save(&a, &img_dir.join(format!("{id}.jpg")))?;
            items.push(Item {
                id: id.clone(),
                judge: "pins".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: vec![],
                text,
                section: String::new(),
                images: vec![format!("{id}.jpg")],
                synthetic: synthetic.map(|s| format!("{s}:{:.2},{:.2}", notes[ni].2, notes[ni].3)),
                source: saved[i].source.clone(),
                batch: None,
            });
        }
        counts.push(write_items(out, "pins", &items)?);
    }

    // ---- coach: one item per observation, on the photo as it came in; deliberate fails borrow an
    // observation made about a different photo.
    {
        let mut obs: Vec<(usize, String, String)> = vec![];
        for &i in &usable {
            if saved[i].suite != Suite::Coach {
                continue;
            }
            for o in saved[i].answer["observations"]
                .as_array()
                .into_iter()
                .flatten()
            {
                if let Some(t) = o["text"].as_str() {
                    obs.push((
                        i,
                        t.to_string(),
                        o["section"].as_str().unwrap_or("").to_string(),
                    ));
                }
            }
        }
        let mut order: Vec<usize> = (0..obs.len()).collect();
        rng.shuffle(&mut order);
        let mut per_case: HashMap<String, usize> = HashMap::new();
        let mut rows: Vec<(usize, Option<usize>)> = vec![];
        let mut used = std::collections::HashSet::new();
        for &k in &order {
            let c = per_case.entry(saved[obs[k].0].case.clone()).or_default();
            if rows.len() == 34 || *c >= 7 || !used.insert(obs[k].1.clone()) {
                continue;
            }
            *c += 1;
            rows.push((k, None));
        }
        // Deliberate fails: a photo (from an observation not used above) shown with an observation
        // made about a different photo.
        let mut fakes = 0;
        for &k in &order {
            if fakes == 16 {
                break;
            }
            if rows.iter().any(|r| r.0 == k) {
                continue;
            }
            let photo = &all[&saved[obs[k].0].case].photo;
            let others: Vec<usize> = (0..obs.len())
                .filter(|&j| {
                    &all[&saved[obs[j].0].case].photo != photo && !used.contains(&obs[j].1)
                })
                .collect();
            if others.is_empty() {
                continue;
            }
            let j = others[rng.below(others.len())];
            used.insert(obs[j].1.clone());
            rows.push((k, Some(j)));
            fakes += 1;
        }
        rng.shuffle(&mut rows);
        let mut items = vec![];
        for (k, (oi, borrowed)) in rows.into_iter().enumerate() {
            let i = obs[oi].0;
            let (text, section, synthetic) = match borrowed {
                Some(j) => (
                    obs[j].1.clone(),
                    obs[j].2.clone(),
                    Some(format!("borrowed:{}", saved[obs[j].0].case)),
                ),
                None => (obs[oi].1.clone(), obs[oi].2.clone(), None),
            };
            let case = &all[&saved[i].case];
            let id = format!("c-{:03}", k + 1);
            let f = frame(&case.photo)?;
            let (before, _) = crate::render_pair(&f, case, &json!([]), model, true)?;
            save(&resize(&before)?, &img_dir.join(format!("{id}.jpg")))?;
            items.push(Item {
                id: id.clone(),
                judge: "coach".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: vec![],
                text,
                section,
                images: vec![format!("{id}.jpg")],
                synthetic,
                source: saved[i].source.clone(),
                batch: None,
            });
        }
        counts.push(write_items(out, "coach", &items)?);
    }
    Ok(counts)
}

/// A fresh batch of items for one judge, appended to its items.jsonl with new ids
/// and tagged `batch`. Uses only answers (match) or observations (coach) that no existing item uses,
/// so the batch can serve as an unseen test set after the first one was spent. Match leaves out
/// answers that crop: crops are checked exactly by code.
#[allow(clippy::too_many_arguments)]
pub fn build_batch(
    cases_dir: &Path,
    raw_dir: &Path,
    runs: &Path,
    out: &Path,
    model: &str,
    seed: u64,
    judge: &str,
    real_n: usize,
    fake_n: usize,
    only_run: Option<&str>,
) -> anyhow::Result<(usize, usize)> {
    anyhow::ensure!(JUDGES.contains(&judge), "judge: match, pins or coach");
    let saved = saved_answers(runs)?;
    let mut all: HashMap<String, PhotoCase> = HashMap::new();
    for s in [Suite::Describe, Suite::Selection, Suite::Coach] {
        for c in cases::photo_cases(cases_dir, s)? {
            all.insert(c.id.clone(), c);
        }
    }
    let mut items = load_items(out, judge)?;
    let batch = format!(
        "b{}",
        items
            .iter()
            .filter_map(|i| i.batch.as_deref())
            .collect::<std::collections::HashSet<_>>()
            .len()
            + 2
    );
    let img_dir = out.join("img");
    let mut rng = Lcg::new(seed);
    let next = |items: &Vec<Item>, prefix: &str| {
        let n = items
            .iter()
            .filter_map(|i| {
                i.id.strip_prefix(prefix)
                    .and_then(|s| s.parse::<usize>().ok())
            })
            .max()
            .unwrap_or(0);
        format!("{prefix}{:03}", n + 1)
    };
    // `only_run`: answers from that run folder only (a spot-check of the judge on new answers).
    let usable: Vec<usize> = (0..saved.len())
        .filter(|&i| {
            all.contains_key(&saved[i].case) && only_run.is_none_or(|r| saved[i].source == r)
        })
        .collect();
    let (mut real, mut fake) = (0, 0);
    if judge == "match" {
        let used: std::collections::HashSet<(String, String)> = items
            .iter()
            .map(|i| (i.source.clone(), i.case.clone()))
            .collect();
        let crops = |a: &Value| crate::last_answer(a).is_some_and(|l| !l["crop"].is_null());
        let pool: Vec<usize> = usable
            .iter()
            .copied()
            .filter(|&i| {
                saved[i].suite != Suite::Coach
                    && all[&saved[i].case].selection.is_none()
                    && !used.contains(&(saved[i].source.clone(), saved[i].case.clone()))
                    && !crops(&saved[i].answer)
            })
            .collect();
        let mut taken = vec![];
        let chosen = pick(&pool, &saved, real_n, 3, &mut rng, &mut taken);
        let spoil_from = pick(&pool, &saved, fake_n * 3, 3, &mut rng, &mut taken);
        let mut rows: Vec<(usize, Value, Option<String>)> = chosen
            .iter()
            .map(|&i| (i, saved[i].answer.clone(), None))
            .collect();
        for &i in &spoil_from {
            if fake == fake_n {
                break;
            }
            if let Some((a, how)) = spoil_match(&saved[i].answer, fake % 2 == 0) {
                fake += 1;
                rows.push((i, a, Some(how)));
            }
        }
        real = chosen.len();
        rng.shuffle(&mut rows);
        for (i, answer, synthetic) in rows {
            let case = &all[&saved[i].case];
            let id = next(&items, "m-");
            let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
            let (before, after) = crate::render_pair(&f, case, &answer, model, true)?;
            let (mut b, mut a) = (resize(&before)?, resize(&after)?);
            let mut legend = String::new();
            if let Some(s) = &case.selection {
                draw_box(&mut b, s.bounds);
                draw_box(&mut a, s.bounds);
                legend = "The amber box is the area the person selected.".into();
            }
            save(&b, &img_dir.join(format!("{id}-before.jpg")))?;
            save(&a, &img_dir.join(format!("{id}-after.jpg")))?;
            items.push(Item {
                id: id.clone(),
                judge: "match".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: case.turns.clone(),
                text: legend,
                section: String::new(),
                images: vec![format!("{id}-before.jpg"), format!("{id}-after.jpg")],
                synthetic,
                source: saved[i].source.clone(),
                batch: Some(batch.clone()),
            });
        }
    } else if judge == "pins" {
        let used: std::collections::HashSet<String> =
            items.iter().map(|i| i.text.clone()).collect();
        let mut notes: Vec<(usize, String, f32, f32)> = vec![];
        for &i in &usable {
            if saved[i].suite == Suite::Coach {
                continue;
            }
            let Some(last) = crate::last_answer(&saved[i].answer) else {
                continue;
            };
            for n in last["notes"].as_array().into_iter().flatten() {
                let (Some(x), Some(y), Some(t)) = (
                    n["point"]["x"].as_f64(),
                    n["point"]["y"].as_f64(),
                    n["text"].as_str(),
                ) else {
                    continue;
                };
                if !used.contains(t) {
                    notes.push((i, t.to_string(), x as f32, y as f32));
                }
            }
        }
        let mut order: Vec<usize> = (0..notes.len()).collect();
        rng.shuffle(&mut order);
        let mut per_case: HashMap<String, usize> = HashMap::new();
        let mut rows: Vec<(usize, bool)> = vec![];
        for k in order {
            let c = per_case.entry(saved[notes[k].0].case.clone()).or_default();
            if *c >= 2 {
                continue;
            }
            if real < real_n {
                rows.push((k, false));
                real += 1;
            } else if fake < fake_n {
                rows.push((k, true));
                fake += 1;
            } else {
                break;
            }
            *c += 1;
        }
        rng.shuffle(&mut rows);
        for (ni, moved) in rows {
            let (i, text, x0, y0) = notes[ni].clone();
            let (mut x, mut y) = (x0, y0);
            if moved {
                // As in build_items: the opposite side of the frame, kept off the very edge.
                x = (1.0 - x).clamp(0.08, 0.92);
                y = (1.0 - y).clamp(0.08, 0.92);
                if ((x - x0).powi(2) + (y - y0).powi(2)).sqrt() < 0.3 {
                    x = (x + 0.45) % 1.0;
                }
            }
            let case = &all[&saved[i].case];
            let id = next(&items, "p-");
            let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
            let (_, after) = crate::render_pair(&f, case, &saved[i].answer, model, true)?;
            let mut a = resize(&after)?;
            draw_ring(&mut a, x, y);
            save(&a, &img_dir.join(format!("{id}.jpg")))?;
            items.push(Item {
                id: id.clone(),
                judge: "pins".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: vec![],
                text,
                section: String::new(),
                images: vec![format!("{id}.jpg")],
                synthetic: moved.then(|| format!("moved:{x0:.2},{y0:.2}")),
                source: saved[i].source.clone(),
                batch: Some(batch.clone()),
            });
        }
    } else {
        let used: std::collections::HashSet<String> =
            items.iter().map(|i| i.text.clone()).collect();
        let mut obs: Vec<(usize, String, String)> = vec![];
        let mut seen = std::collections::HashSet::new();
        for &i in &usable {
            if saved[i].suite != Suite::Coach {
                continue;
            }
            for o in saved[i].answer["observations"]
                .as_array()
                .into_iter()
                .flatten()
            {
                if let Some(t) = o["text"].as_str() {
                    if !used.contains(t) && seen.insert(t.to_string()) {
                        obs.push((
                            i,
                            t.to_string(),
                            o["section"].as_str().unwrap_or("").to_string(),
                        ));
                    }
                }
            }
        }
        let mut order: Vec<usize> = (0..obs.len()).collect();
        rng.shuffle(&mut order);
        let mut per_case: HashMap<String, usize> = HashMap::new();
        let mut rows: Vec<(usize, Option<usize>)> = vec![];
        let mut spent = std::collections::HashSet::new();
        for &k in &order {
            let c = per_case.entry(saved[obs[k].0].case.clone()).or_default();
            if real == real_n || *c >= 6 {
                continue;
            }
            *c += 1;
            real += 1;
            spent.insert(k);
            rows.push((k, None));
        }
        for &k in &order {
            if fake == fake_n {
                break;
            }
            if spent.contains(&k) {
                continue;
            }
            let photo = &all[&saved[obs[k].0].case].photo;
            let others: Vec<usize> = (0..obs.len())
                .filter(|&j| {
                    !spent.contains(&j) && j != k && &all[&saved[obs[j].0].case].photo != photo
                })
                .collect();
            if others.is_empty() {
                continue;
            }
            let j = others[rng.below(others.len())];
            spent.insert(j);
            spent.insert(k);
            rows.push((k, Some(j)));
            fake += 1;
        }
        rng.shuffle(&mut rows);
        for (oi, borrowed) in rows {
            let i = obs[oi].0;
            let (text, section, synthetic) = match borrowed {
                Some(j) => (
                    obs[j].1.clone(),
                    obs[j].2.clone(),
                    Some(format!("borrowed:{}", saved[obs[j].0].case)),
                ),
                None => (obs[oi].1.clone(), obs[oi].2.clone(), None),
            };
            let case = &all[&saved[i].case];
            let id = next(&items, "c-");
            let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
            let (before, _) = crate::render_pair(&f, case, &json!([]), model, true)?;
            save(&resize(&before)?, &img_dir.join(format!("{id}.jpg")))?;
            items.push(Item {
                id,
                judge: "coach".into(),
                case: case.id.clone(),
                photo: case.photo.clone(),
                request: vec![],
                text,
                section,
                images: vec![],
                synthetic,
                source: saved[i].source.clone(),
                batch: Some(batch.clone()),
            });
            let last = items.last_mut().unwrap();
            last.images = vec![format!("{}.jpg", last.id)];
        }
    }
    write_items(out, judge, &items)?;
    Ok((real, fake))
}

fn write_items(out: &Path, judge: &str, items: &[Item]) -> anyhow::Result<(String, usize, usize)> {
    let dir = out.join(judge);
    std::fs::create_dir_all(&dir)?;
    let mut s = String::new();
    for it in items {
        s.push_str(&serde_json::to_string(it)?);
        s.push('\n');
    }
    std::fs::write(dir.join("items.jsonl"), s)?;
    let fake = items.iter().filter(|i| i.synthetic.is_some()).count();
    Ok((judge.into(), items.len() - fake, fake))
}

pub fn load_items(dir: &Path, judge: &str) -> anyhow::Result<Vec<Item>> {
    let p = dir.join(judge).join("items.jsonl");
    std::fs::read_to_string(&p)
        .with_context(|| format!("no {}: pe eval judge items first", p.display()))?
        .lines()
        .filter(|l| !l.trim().is_empty())
        .map(|l| Ok(serde_json::from_str(l)?))
        .collect()
}

// ---------------------------------------------------------------------------------------------
// Labels and splits

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Label {
    /// "pass", "fail" or "skip" (unsure; left out of the splits).
    pub label: String,
    #[serde(default)]
    pub reason: String,
}

pub fn load_labels(dir: &Path, judge: &str) -> anyhow::Result<BTreeMap<String, Label>> {
    let p = dir.join(judge).join("labels.json");
    if !p.exists() {
        return Ok(BTreeMap::new());
    }
    Ok(serde_json::from_slice(&std::fs::read(p)?)?)
}

/// Stratified split (by label and by real/deliberate): about 15% train, 45% dev, 40% test.
pub fn split(
    items: &[Item],
    labels: &BTreeMap<String, Label>,
    seed: u64,
) -> BTreeMap<String, String> {
    let mut groups: BTreeMap<(String, bool), Vec<String>> = BTreeMap::new();
    for it in items {
        let Some(l) = labels.get(&it.id) else {
            continue;
        };
        if l.label != "pass" && l.label != "fail" {
            continue;
        }
        groups
            .entry((l.label.clone(), it.synthetic.is_some()))
            .or_default()
            .push(it.id.clone());
    }
    let mut rng = Lcg::new(seed);
    let mut out = BTreeMap::new();
    for (_, mut ids) in groups {
        rng.shuffle(&mut ids);
        let n = ids.len();
        let train = ((n as f64) * 0.15).round() as usize;
        let dev = ((n as f64) * 0.45).round() as usize;
        for (k, id) in ids.into_iter().enumerate() {
            let s = if k < train {
                "train"
            } else if k < train + dev {
                "dev"
            } else {
                "test"
            };
            out.insert(id, s.to_string());
        }
    }
    out
}

// ---------------------------------------------------------------------------------------------
// Agreement statistics

#[derive(Default, Debug, Clone, Copy, PartialEq)]
pub struct Confusion {
    /// Human Pass, judge Pass.
    pub tp: usize,
    /// Human Pass, judge Fail.
    pub fn_: usize,
    /// Human Fail, judge Fail.
    pub tn: usize,
    /// Human Fail, judge Pass.
    pub fp: usize,
}

impl Confusion {
    pub fn from(pairs: &[(bool, bool)]) -> Self {
        let mut c = Confusion::default();
        for &(human, judge) in pairs {
            match (human, judge) {
                (true, true) => c.tp += 1,
                (true, false) => c.fn_ += 1,
                (false, false) => c.tn += 1,
                (false, true) => c.fp += 1,
            }
        }
        c
    }
    /// When the human says Pass, how often the judge agrees.
    pub fn tpr(&self) -> Option<f64> {
        let n = self.tp + self.fn_;
        (n > 0).then(|| self.tp as f64 / n as f64)
    }
    /// When the human says Fail, how often the judge agrees.
    pub fn tnr(&self) -> Option<f64> {
        let n = self.tn + self.fp;
        (n > 0).then(|| self.tn as f64 / n as f64)
    }
}

/// 95% Wilson interval for k of n.
pub fn wilson(k: usize, n: usize) -> Option<(f64, f64)> {
    if n == 0 {
        return None;
    }
    let (z, nf, p) = (1.96f64, n as f64, k as f64 / n as f64);
    let d = 1.0 + z * z / nf;
    let c = (p + z * z / (2.0 * nf)) / d;
    let h = z * ((p * (1.0 - p) / nf) + z * z / (4.0 * nf * nf)).sqrt() / d;
    Some(((c - h).max(0.0), (c + h).min(1.0)))
}

/// The true pass rate given the judge's observed pass rate and its known TPR/TNR, clipped to 0–1.
/// None when the judge is no better than chance (TPR + TNR − 1 near 0).
pub fn rogan_gladen(p_obs: f64, tpr: f64, tnr: f64) -> Option<f64> {
    let d = tpr + tnr - 1.0;
    (d.abs() > 1e-6).then(|| ((p_obs + tnr - 1.0) / d).clamp(0.0, 1.0))
}

/// 95% bootstrap interval for the corrected pass rate, resampling the labelled (human, judge) pairs.
pub fn bootstrap_ci(
    pairs: &[(bool, bool)],
    p_obs: f64,
    rounds: usize,
    seed: u64,
) -> Option<(f64, f64)> {
    if pairs.is_empty() {
        return None;
    }
    let mut rng = Lcg::new(seed);
    let mut est = vec![];
    for _ in 0..rounds {
        let sample: Vec<(bool, bool)> = (0..pairs.len())
            .map(|_| pairs[rng.below(pairs.len())])
            .collect();
        let c = Confusion::from(&sample);
        if let Some(t) = c
            .tpr()
            .zip(c.tnr())
            .and_then(|(tpr, tnr)| rogan_gladen(p_obs, tpr, tnr))
        {
            est.push(t);
        }
    }
    if est.is_empty() {
        return None;
    }
    est.sort_by(|a, b| a.total_cmp(b));
    let at = |q: f64| est[((est.len() - 1) as f64 * q).round() as usize];
    Some((at(0.025), at(0.975)))
}

// ---------------------------------------------------------------------------------------------
// The judge

#[derive(Deserialize, Debug, Clone)]
pub struct FewShot {
    pub id: String,
    pub critique: String,
    pub result: String,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct Verdict {
    pub id: String,
    pub critique: String,
    pub pass: bool,
    pub human: bool,
    pub synthetic: bool,
    pub cost: f64,
}

fn image_block(img_dir: &Path, name: &str) -> anyhow::Result<Value> {
    let bytes =
        std::fs::read(img_dir.join(name)).with_context(|| format!("missing image {name}"))?;
    Ok(
        json!({"type": "image", "source": {"type": "base64", "media_type": "image/jpeg",
        "data": base64::engine::general_purpose::STANDARD.encode(bytes)}}),
    )
}

/// How much AFTER differs from BEFORE over the whole frame, as a reading aid for the match judge:
/// vision models miss global shifts a person sees at once. 0–255 scale. Part of the cache key via
/// MEASURE_VERSION, since the images themselves are not.
fn measure(before: &Path, after: &Path) -> Option<String> {
    let a = image::open(before).ok()?.to_rgb8();
    let b = image::open(after).ok()?.to_rgb8();
    if a.dimensions() != b.dimensions() {
        return None;
    }
    let n = (a.width() * a.height()) as f64;
    let (mut diff, mut dl, mut dw) = (0.0f64, 0.0f64, 0.0f64);
    for (p, q) in a.pixels().zip(b.pixels()) {
        let d = |k: usize| q[k] as f64 - p[k] as f64;
        diff += (d(0).abs() + d(1).abs() + d(2).abs()) / 3.0;
        dl += 0.2126 * d(0) + 0.7152 * d(1) + 0.0722 * d(2);
        dw += d(0) - d(2);
    }
    Some(format!(
        "Measured change, whole frame (0–255): average pixel difference {:.1}; brightness {:+.1}; warmth (red minus blue) {:+.1}.\n",
        diff / n,
        dl / n,
        dw / n
    ))
}
const MEASURE_VERSION: &str = "measure-v2";

/// The item as the judge sees it: its text, then its images, each introduced.
fn item_blocks(it: &Item, img_dir: &Path) -> anyhow::Result<Vec<Value>> {
    let mut b = vec![];
    match it.judge.as_str() {
        "match" => {
            let mut req = String::new();
            for (k, t) in it.request.iter().enumerate() {
                req.push_str(&if k == 0 {
                    format!("Request: {t}\n")
                } else {
                    format!("Follow-up {k}: {t}\n")
                });
            }
            if !it.text.is_empty() {
                req.push_str(&it.text);
                req.push('\n');
            }
            if it.request.len() > 1 {
                req.push_str("BEFORE is the original photo, before any of these requests. AFTER is the result after all of them.\n");
            }
            if it.images.len() == 2 {
                // A whole-frame number misleads when the request is about a selected area.
                let selected = it.text.contains("amber box");
                if !selected {
                    if let Some(m) =
                        measure(&img_dir.join(&it.images[0]), &img_dir.join(&it.images[1]))
                    {
                        req.push_str(&m);
                    }
                }
                b.push(json!({"type": "text", "text": req}));
                b.push(json!({"type": "text", "text": "BEFORE:"}));
                b.push(image_block(img_dir, &it.images[0])?);
                b.push(json!({"type": "text", "text": "AFTER:"}));
                b.push(image_block(img_dir, &it.images[1])?);
            }
        }
        "pins" => {
            b.push(json!({"type": "text", "text": format!("Note: {}\nThe pin is the amber ring.", it.text)}));
            b.push(image_block(img_dir, &it.images[0])?);
        }
        _ => {
            b.push(json!({"type": "text", "text": format!("Section: {}\nObservation: {}", it.section, it.text)}));
            b.push(image_block(img_dir, &it.images[0])?);
        }
    }
    Ok(b)
}

/// The request for one item: the judge's prompt (cached), the few-shot examples with their images
/// (cached), then the item.
pub fn judge_body(
    judge_dir: &Path,
    img_dir: &Path,
    items: &HashMap<String, Item>,
    shots: &[FewShot],
    it: &Item,
    model: &str,
) -> anyhow::Result<Value> {
    let system = std::fs::read_to_string(judge_dir.join("prompt.md"))
        .with_context(|| format!("no prompt.md in {}", judge_dir.display()))?;
    let mut content: Vec<Value> = vec![];
    if !shots.is_empty() {
        content.push(json!({"type": "text", "text": "## Examples"}));
        for (k, s) in shots.iter().enumerate() {
            let ex = items
                .get(&s.id)
                .with_context(|| format!("few-shot {} is not an item", s.id))?;
            content.push(json!({"type": "text", "text": format!("### Example {}", k + 1)}));
            content.extend(item_blocks(ex, img_dir)?);
            content.push(json!({"type": "text", "text": format!("Critique: {}\nResult: {}", s.critique, s.result)}));
        }
        if let Some(last) = content.last_mut() {
            last["cache_control"] = json!({"type": "ephemeral"});
        }
    }
    content.push(json!({"type": "text", "text": "## Evaluate this one"}));
    content.extend(item_blocks(it, img_dir)?);
    let schema = json!({
        "type": "object",
        "properties": {
            "critique": {"type": "string"},
            "result": {"type": "string", "enum": ["Pass", "Fail"]}
        },
        "required": ["critique", "result"],
        "additionalProperties": false
    });
    Ok(json!({
        "model": model,
        "max_tokens": 8000,
        "system": [{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
        "messages": [{"role": "user", "content": content}],
        "output_config": {"effort": EFFORT, "format": {"type": "json_schema", "schema": schema}}
    }))
}

pub struct RunCfg<'a> {
    pub dir: &'a Path,
    pub judge: &'a str,
    pub split: &'a str,
    pub model: &'a str,
    pub key: &'a str,
    pub live: bool,
    pub max_spend: f64,
}

/// Run the judge over one split's labelled items. Answers are cached by request fingerprint in
/// evals/judges/<judge>/cache (committed), so a re-run with no change costs nothing.
pub fn run(cfg: &RunCfg) -> anyhow::Result<(Vec<Verdict>, f64)> {
    let jd = cfg.dir.join(cfg.judge);
    let img_dir = cfg.dir.join("img");
    let items = load_items(cfg.dir, cfg.judge)?;
    let labels = load_labels(cfg.dir, cfg.judge)?;
    let splits: BTreeMap<String, String> = serde_json::from_slice(
        &std::fs::read(jd.join("splits.json"))
            .context("no splits.json: pe eval judge split first")?,
    )?;
    let shots: Vec<FewShot> = if jd.join("fewshot.json").exists() {
        serde_json::from_slice(&std::fs::read(jd.join("fewshot.json"))?)?
    } else {
        vec![]
    };
    for s in &shots {
        if splits.get(&s.id).map(String::as_str) != Some("train") {
            bail!(
                "few-shot {} is not in the train split (that would leak dev/test into the prompt)",
                s.id
            );
        }
    }
    let by_id: HashMap<String, Item> = items.iter().map(|i| (i.id.clone(), i.clone())).collect();
    let cache = jd.join("cache");
    std::fs::create_dir_all(&cache)?;
    let mut out = vec![];
    let mut spent = 0.0;
    for it in &items {
        if splits.get(&it.id).map(String::as_str) != Some(cfg.split) || !in_scope(it) {
            continue;
        }
        let human = labels[&it.id].label == "pass";
        let Some((pass, critique, cost)) = judge_one(
            &jd,
            &img_dir,
            &by_id,
            &shots,
            it,
            cfg.model,
            cfg.key,
            cfg.live,
            &mut spent,
            cfg.max_spend,
        )?
        else {
            eprintln!("  {}: no cached verdict (run with --live)", it.id);
            continue;
        };
        out.push(Verdict {
            id: it.id.clone(),
            critique,
            pass,
            human,
            synthetic: it.synthetic.is_some(),
            cost,
        });
    }
    Ok((out, spent))
}

/// One verdict: from the cache, or (with `live`) from the API. The cache key covers everything the
/// judge is sent except the image bytes (the images are made from the item and stay out of git):
/// prompt, examples, the item, model and effort. Returns (pass, critique, cost), or None when there
/// is no cached verdict and the run is not live.
#[allow(clippy::too_many_arguments)]
fn judge_one(
    jd: &Path,
    img_dir: &Path,
    by_id: &HashMap<String, Item>,
    shots: &[FewShot],
    it: &Item,
    model: &str,
    key: &str,
    live: bool,
    spent: &mut f64,
    max_spend: f64,
) -> anyhow::Result<Option<(bool, String, f64)>> {
    let fp = {
        use sha2::{Digest, Sha256};
        let mut h = Sha256::new();
        h.update(std::fs::read(jd.join("prompt.md")).unwrap_or_default());
        for s in shots {
            h.update(serde_json::to_vec(&by_id.get(&s.id))?);
            h.update(s.critique.as_bytes());
            h.update(s.result.as_bytes());
        }
        h.update(serde_json::to_vec(it)?);
        h.update(model.as_bytes());
        h.update(EFFORT.as_bytes());
        if it.judge == "match" {
            h.update(MEASURE_VERSION.as_bytes());
        }
        h.finalize()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<String>()
    };
    let cache = jd.join("cache");
    std::fs::create_dir_all(&cache)?;
    let path = cache.join(format!("{}-{}.json", it.id, &fp[..16]));
    let (resp, cost) = if path.exists() {
        (
            serde_json::from_slice::<Value>(&std::fs::read(&path)?)?,
            0.0,
        )
    } else if live {
        let body = judge_body(jd, img_dir, by_id, shots, it, model)?;
        if *spent >= max_spend {
            bail!("stopped at ${spent:.2}: --max-spend reached");
        }
        let v = pe_assist::post(key, &body).map_err(|e| anyhow::anyhow!("{e:?}"))?;
        std::fs::write(&path, serde_json::to_vec_pretty(&v)?)?;
        let u: pe_assist::Usage = serde_json::from_value(v["usage"].clone()).unwrap_or_default();
        let c = pe_assist::cost(model, &u);
        *spent += c;
        (v, c)
    } else {
        return Ok(None);
    };
    let text = resp["content"]
        .as_array()
        .and_then(|a| a.iter().find(|b| b["type"] == "text"))
        .and_then(|b| b["text"].as_str())
        .unwrap_or("{}");
    let v: Value = serde_json::from_str(text).unwrap_or(json!({}));
    Ok(Some((
        v["result"] == "Pass",
        v["critique"].as_str().unwrap_or("").to_string(),
        cost,
    )))
}

/// What a judge is used for. `match` judges whole-photo requests only: on a selected area the change is
/// local and small, the judge failed every such item on test, and the code checks already cover
/// selections (local direction, the rest untouched).
pub fn in_scope(it: &Item) -> bool {
    it.judge != "match" || !it.text.contains("amber box")
}

/// Judges that met the bar (TPR and TNR both at least `BAR`) on their test split, with the test
/// pairs (human, judge) used to correct pass rates and bootstrap their intervals.
pub const BAR: f64 = 0.8;
pub struct Validated {
    pub judge: String,
    pub tpr: f64,
    pub tnr: f64,
    pub pairs: Vec<(bool, bool)>,
}

pub fn validated(dir: &Path) -> Vec<Validated> {
    let mut out = vec![];
    for j in JUDGES {
        let Ok(bytes) = std::fs::read(dir.join(j).join("test-verdicts.json")) else {
            continue;
        };
        let Ok(vs) = serde_json::from_slice::<Vec<Verdict>>(&bytes) else {
            continue;
        };
        let pairs: Vec<(bool, bool)> = vs.iter().map(|v| (v.human, v.pass)).collect();
        let c = Confusion::from(&pairs);
        if let Some((tpr, tnr)) = c.tpr().zip(c.tnr()) {
            if tpr >= BAR && tnr >= BAR {
                out.push(Validated {
                    judge: j.to_string(),
                    tpr,
                    tnr,
                    pairs,
                });
            }
        }
    }
    out
}

/// Items for the validated judges from one eval run's answers: each whole-photo answer (before and
/// after), every pin note with a point (on the after image) and every coach observation (on the photo
/// as it came in).
fn run_items(
    results: &[crate::CaseResult],
    cases_dir: &Path,
    raw_dir: &Path,
    img_dir: &Path,
    model: &str,
    judges: &[&str],
) -> anyhow::Result<Vec<Item>> {
    use sha2::{Digest, Sha256};
    let mut all: HashMap<String, PhotoCase> = HashMap::new();
    for s in [Suite::Describe, Suite::Selection, Suite::Coach] {
        for c in cases::photo_cases(cases_dir, s)? {
            all.insert(c.id.clone(), c);
        }
    }
    let run_dir = img_dir.join("run");
    std::fs::create_dir_all(&run_dir)?;
    let mut items = vec![];
    for r in results {
        if r.status != crate::Status::Scored {
            continue;
        }
        let Some(case) = all.get(&r.id) else { continue };
        let tag: String = Sha256::digest(serde_json::to_vec(&r.trace)?)
            .iter()
            .take(6)
            .map(|b| format!("{b:02x}"))
            .collect();
        let source = format!("{}@{tag}", r.id);
        if r.suite == Suite::Coach {
            if !judges.contains(&"coach") {
                continue;
            }
            let obs: Vec<(String, String)> = r.trace["observations"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|o| {
                    Some((
                        o["text"].as_str()?.to_string(),
                        o["section"].as_str().unwrap_or("").to_string(),
                    ))
                })
                .collect();
            if obs.is_empty() {
                continue;
            }
            let name = format!("run/{}-{tag}.jpg", r.id);
            if !img_dir.join(&name).exists() {
                let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
                let (before, _) = crate::render_pair(&f, case, &json!([]), model, true)?;
                save(&resize(&before)?, &img_dir.join(&name))?;
            }
            for (k, (text, section)) in obs.into_iter().enumerate() {
                items.push(Item {
                    id: format!("run-{}-{tag}-o{k}", r.id),
                    judge: "coach".into(),
                    case: case.id.clone(),
                    photo: case.photo.clone(),
                    request: vec![],
                    text,
                    section,
                    images: vec![name.clone()],
                    synthetic: None,
                    source: source.clone(),
                    batch: None,
                });
            }
        } else {
            if judges.contains(&"match")
                && case.selection.is_none()
                && crate::last_answer(&r.trace).is_some_and(|l| l["crop"].is_null())
            {
                let (b, a) = (
                    format!("run/{}-{tag}-before.jpg", r.id),
                    format!("run/{}-{tag}-after.jpg", r.id),
                );
                if !img_dir.join(&a).exists() {
                    let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
                    let (before, after) = crate::render_pair(&f, case, &r.trace, model, true)?;
                    save(&resize(&before)?, &img_dir.join(&b))?;
                    save(&resize(&after)?, &img_dir.join(&a))?;
                }
                items.push(Item {
                    id: format!("run-{}-{tag}-m", r.id),
                    judge: "match".into(),
                    case: case.id.clone(),
                    photo: case.photo.clone(),
                    request: case.turns.clone(),
                    text: String::new(),
                    section: String::new(),
                    images: vec![b, a],
                    synthetic: None,
                    source: source.clone(),
                    batch: None,
                });
            }
            if judges.contains(&"pins") {
                let Some(last) = crate::last_answer(&r.trace) else {
                    continue;
                };
                let notes: Vec<(String, f32, f32)> = last["notes"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|n| {
                        Some((
                            n["text"].as_str()?.to_string(),
                            n["point"]["x"].as_f64()? as f32,
                            n["point"]["y"].as_f64()? as f32,
                        ))
                    })
                    .collect();
                if notes.is_empty() {
                    continue;
                }
                let f = pe_raw::decode_file(raw_dir.join(&case.photo))?;
                let (_, after) = crate::render_pair(&f, case, &r.trace, model, true)?;
                let base = resize(&after)?;
                for (k, (text, x, y)) in notes.into_iter().enumerate() {
                    let name = format!("run/{}-{tag}-n{k}.jpg", r.id);
                    let mut a = base.clone();
                    draw_ring(&mut a, x, y);
                    save(&a, &img_dir.join(&name))?;
                    items.push(Item {
                        id: format!("run-{}-{tag}-n{k}", r.id),
                        judge: "pins".into(),
                        case: case.id.clone(),
                        photo: case.photo.clone(),
                        request: vec![],
                        text,
                        section: String::new(),
                        images: vec![name],
                        synthetic: None,
                        source: format!("{source}@{x:.3},{y:.3}"),
                        batch: None,
                    });
                }
            }
        }
    }
    Ok(items)
}

/// Run the validated judges over one eval run's answers and report, per judge, the raw pass rate,
/// the pass rate corrected for the judge's measured errors (Rogan–Gladen) and a 95% bootstrap
/// interval over the judge's test labels. Verdicts are cached like the validation runs.
#[allow(clippy::too_many_arguments)]
pub fn judge_results(
    dir: &Path,
    cases_dir: &Path,
    raw_dir: &Path,
    results: &[crate::CaseResult],
    answer_model: &str,
    model: &str,
    key: &str,
    live: bool,
    max_spend: f64,
) -> anyhow::Result<(String, f64)> {
    let ok = validated(dir);
    let names: Vec<&str> = ok.iter().map(|v| v.judge.as_str()).collect();
    let img_dir = dir.join("img");
    let items = run_items(results, cases_dir, raw_dir, &img_dir, answer_model, &names)?;
    let mut spent = 0.0;
    let mut fails: Vec<String> = vec![];
    let mut md = String::from("## LLM judges\n\nOnly judges that met the bar on unseen test labels (TPR and TNR at least 80%) run here.\n\n");
    md += "| Judge | Items | Judge says Pass | Corrected pass rate | 95% CI | Judge test TPR / TNR |\n|---|---|---|---|---|---|\n";
    for v in &ok {
        let jd = dir.join(&v.judge);
        let labelled = load_items(dir, &v.judge)?;
        let by_id: HashMap<String, Item> =
            labelled.iter().map(|i| (i.id.clone(), i.clone())).collect();
        let shots: Vec<FewShot> = if jd.join("fewshot.json").exists() {
            serde_json::from_slice(&std::fs::read(jd.join("fewshot.json"))?)?
        } else {
            vec![]
        };
        let mut pass = 0;
        let mut n = 0;
        let mut missing = 0;
        for it in items.iter().filter(|i| i.judge == v.judge) {
            match judge_one(
                &jd, &img_dir, &by_id, &shots, it, model, key, live, &mut spent, max_spend,
            )? {
                Some((p, critique, _)) => {
                    n += 1;
                    pass += p as usize;
                    if !p {
                        fails.push(format!(
                            "- **{}** ({}): {}\n  Judge: {}\n",
                            it.case, v.judge, it.text, critique
                        ));
                    }
                }
                None => missing += 1,
            }
        }
        let name = match v.judge.as_str() {
            "pins" => "Pins on the named thing",
            "match" => "Result matches the request (whole photo)",
            "coach" => "Coach observation is true",
            _ => "Result matches the request",
        };
        if n == 0 {
            md += &format!(
                "| {name} | 0 ({missing} not judged yet: --live) | – | – | – | {} / {} |\n",
                pct(Some(v.tpr)),
                pct(Some(v.tnr))
            );
            continue;
        }
        let p_obs = pass as f64 / n as f64;
        let theta = rogan_gladen(p_obs, v.tpr, v.tnr);
        let ci = bootstrap_ci(&v.pairs, p_obs, 2000, 7)
            .map(|(a, b)| format!("{:.0}–{:.0}%", a * 100.0, b * 100.0))
            .unwrap_or_default();
        let more = if missing > 0 {
            format!(" (+{missing} not judged: --live)")
        } else {
            String::new()
        };
        md += &format!(
            "| {name} | {n}{more} | {} ({pass}/{n}) | {} | {ci} | {} / {} |\n",
            pct(Some(p_obs)),
            pct(theta),
            pct(Some(v.tpr)),
            pct(Some(v.tnr))
        );
    }
    if !fails.is_empty() {
        md += &format!("\n### Judged Fail ({})\n\n{}", fails.len(), fails.join(""));
    }
    let skipped: Vec<&str> = JUDGES
        .iter()
        .copied()
        .filter(|j| !names.contains(j))
        .collect();
    if !skipped.is_empty() {
        md += &format!(
            "\nNot run (did not meet the bar on test, see evals/judges/README.md): {}.\n",
            skipped.join(", ")
        );
    }
    md += "\nThe corrected rate removes the judge's known errors: θ = (p + TNR − 1) / (TPR + TNR − 1). The interval resamples the judge's test labels, so it reflects how well the judge itself is known.\n";
    Ok((md, spent))
}

fn pct(x: Option<f64>) -> String {
    x.map(|v| format!("{:.0}%", v * 100.0))
        .unwrap_or_else(|| "–".into())
}

fn ci(k: usize, n: usize) -> String {
    wilson(k, n)
        .map(|(a, b)| format!("{:.0}–{:.0}%", a * 100.0, b * 100.0))
        .unwrap_or_default()
}

/// The agreement report: confusion table, TPR/TNR with intervals (all items, and real answers only),
/// and every disagreement with the judge's critique.
pub fn report(
    judge: &str,
    split: &str,
    model: &str,
    verdicts: &[Verdict],
    items: &[Item],
    labels: &BTreeMap<String, Label>,
) -> String {
    let pairs: Vec<(bool, bool)> = verdicts.iter().map(|v| (v.human, v.pass)).collect();
    let real: Vec<(bool, bool)> = verdicts
        .iter()
        .filter(|v| !v.synthetic)
        .map(|v| (v.human, v.pass))
        .collect();
    let c = Confusion::from(&pairs);
    let r = Confusion::from(&real);
    let mut s = format!(
        "# Judge `{judge}` on {split} ({} items, {model})\n\n",
        verdicts.len()
    );
    s.push_str("| | Judge Pass | Judge Fail |\n|---|---|---|\n");
    s.push_str(&format!(
        "| **Human Pass** | {} | {} |\n| **Human Fail** | {} | {} |\n\n",
        c.tp, c.fn_, c.fp, c.tn
    ));
    s.push_str(
        "| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |\n|---|---|---|\n",
    );
    s.push_str(&format!(
        "| All items | {} ({}/{}, 95% CI {}) | {} ({}/{}, 95% CI {}) |\n",
        pct(c.tpr()),
        c.tp,
        c.tp + c.fn_,
        ci(c.tp, c.tp + c.fn_),
        pct(c.tnr()),
        c.tn,
        c.tn + c.fp,
        ci(c.tn, c.tn + c.fp)
    ));
    s.push_str(&format!(
        "| Real answers only | {} ({}/{}) | {} ({}/{}) |\n\n",
        pct(r.tpr()),
        r.tp,
        r.tp + r.fn_,
        pct(r.tnr()),
        r.tn,
        r.tn + r.fp
    ));
    s.push_str("Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the\nreal-only row is the honest TNR when it has enough Fail labels.\n\n## Disagreements\n\n");
    let by_id: HashMap<&str, &Item> = items.iter().map(|i| (i.id.as_str(), i)).collect();
    let mut any = false;
    for v in verdicts.iter().filter(|v| v.human != v.pass) {
        any = true;
        let it = by_id[v.id.as_str()];
        let what = if it.judge == "match" {
            it.request.join(" → ")
        } else {
            it.text.clone()
        };
        s.push_str(&format!(
            "### {} — human {}, judge {}{}\n\n- Item: {} ({})\n- Your reason: {}\n- Judge: {}\n\n",
            v.id,
            if v.human { "Pass" } else { "Fail" },
            if v.pass { "Pass" } else { "Fail" },
            if v.human {
                " (false fail: too strict)"
            } else {
                " (false pass: too lenient)"
            },
            what,
            it.case,
            labels
                .get(&v.id)
                .map(|l| l.reason.as_str())
                .filter(|r| !r.is_empty())
                .unwrap_or("–"),
            v.critique.replace('\n', " ")
        ));
    }
    if !any {
        s.push_str("None.\n");
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tpr_tnr_from_pairs() {
        // 8 human Pass (7 judged Pass), 4 human Fail (3 judged Fail).
        let mut p = vec![(true, true); 7];
        p.push((true, false));
        p.extend([(false, false); 3]);
        p.push((false, true));
        let c = Confusion::from(&p);
        assert_eq!(
            c,
            Confusion {
                tp: 7,
                fn_: 1,
                tn: 3,
                fp: 1
            }
        );
        assert!((c.tpr().unwrap() - 0.875).abs() < 1e-9);
        assert!((c.tnr().unwrap() - 0.75).abs() < 1e-9);
        assert_eq!(Confusion::from(&[(true, true)]).tnr(), None);
    }

    #[test]
    fn rogan_gladen_matches_the_worked_example() {
        // validate-evaluator skill: TPR 0.92, TNR 0.88, observed 0.80 → 0.85.
        let t = rogan_gladen(0.80, 0.92, 0.88).unwrap();
        assert!((t - 0.85).abs() < 1e-9, "{t}");
        assert_eq!(rogan_gladen(0.5, 0.5, 0.5), None);
        assert_eq!(rogan_gladen(0.99, 0.9, 0.9), Some(1.0));
    }

    #[test]
    fn wilson_interval_is_sane() {
        let (a, b) = wilson(18, 20).unwrap();
        assert!(a > 0.68 && a < 0.72 && b > 0.96 && b < 0.99, "{a} {b}");
        assert_eq!(wilson(0, 0), None);
    }

    #[test]
    fn bootstrap_brackets_the_point_estimate() {
        let mut p = vec![(true, true); 23];
        p.extend([(true, false); 2]);
        p.extend([(false, false); 22]);
        p.extend([(false, true); 3]);
        let c = Confusion::from(&p);
        let t = rogan_gladen(0.8, c.tpr().unwrap(), c.tnr().unwrap()).unwrap();
        let (lo, hi) = bootstrap_ci(&p, 0.8, 2000, 7).unwrap();
        assert!(lo <= t && t <= hi && lo < hi, "{lo} {t} {hi}");
    }

    #[test]
    fn split_is_stratified_and_stable() {
        let items: Vec<Item> = (0..40)
            .map(|k| Item {
                id: format!("x-{k:03}"),
                judge: "pins".into(),
                case: "d01".into(),
                photo: String::new(),
                request: vec![],
                text: String::new(),
                section: String::new(),
                images: vec![],
                synthetic: (k >= 30).then(|| "moved".into()),
                source: String::new(),
                batch: None,
            })
            .collect();
        let labels: BTreeMap<String, Label> = items
            .iter()
            .enumerate()
            .map(|(k, i)| {
                (
                    i.id.clone(),
                    Label {
                        label: if k < 20 { "pass" } else { "fail" }.into(),
                        reason: String::new(),
                    },
                )
            })
            .collect();
        let a = split(&items, &labels, 1);
        assert_eq!(a, split(&items, &labels, 1));
        let n = |s: &str| a.values().filter(|v| *v == s).count();
        assert_eq!(n("train") + n("dev") + n("test"), 40);
        assert!(
            n("train") >= 4 && n("dev") >= 16 && n("test") >= 14,
            "{} {} {}",
            n("train"),
            n("dev"),
            n("test")
        );
        // Each split has both labels.
        for s in ["train", "dev", "test"] {
            let pass = a
                .iter()
                .filter(|(id, v)| *v == s && labels[*id].label == "pass")
                .count();
            assert!(
                pass > 0 && pass < a.values().filter(|v| *v == s).count(),
                "{s}"
            );
        }
    }

    #[test]
    fn spoiling_flips_or_shrinks() {
        let a = json!([{"changes": [{"key": "exposure", "from": 0.0, "to": 1.0}, {"key": "contrast", "from": 0.0, "to": 5.0}]}]);
        let (f, how) = spoil_match(&a, true).unwrap();
        assert!(how.starts_with("flip:"));
        let flipped: Vec<f64> = f[0]["changes"]
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c["to"].as_f64().unwrap())
            .collect();
        assert!(flipped.contains(&-1.0) || flipped.contains(&-5.0));
        let (s, _) = spoil_match(&a, false).unwrap();
        assert!((s[0]["changes"][1]["to"].as_f64().unwrap() - 0.75).abs() < 1e-9);
    }
}
