//! Evals for Assist (evals/README.md). Cases in `evals/cases`, Claude's answers cached in `evals/cache`.
//!
//! A cache entry holds a fingerprint of the request *without its image* (system prompt, schema, slider
//! table, prompts, history, selection), the photo's as-shot white balance and preview statistics, and
//! the raw API response. A replay needs no key, no network and no raw files, so it runs in `cargo test`;
//! a prompt or schema change alters the fingerprint, and the case reports "needs a live run".

pub mod cases;
pub mod checks;
pub mod judges;

use cases::{CollectionCase, PhotoCase, Suite};
use checks::Outcome;
use pe_assist::{PreviewStats, Rect, Request, Selection, Turn, TurnChange, Vocabulary};
use pe_pipeline::Settings;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// The library the collection cases describe, and their "today" (fixed, so answers stay comparable).
pub const TODAY: &str = "2026-12-02";

pub fn vocabulary() -> Vocabulary {
    Vocabulary {
        keywords: ["Birds", "Family", "Holiday > Spain", "Landscape"]
            .map(String::from)
            .to_vec(),
        cameras: ["Canon EOS R6", "Nikon D750", "Fujifilm X-T4"]
            .map(String::from)
            .to_vec(),
        lenses: vec![],
        collections: vec![(1, "Portfolio".into())],
        subjects: ["sky", "beach", "dog", "bird", "person"]
            .map(String::from)
            .to_vec(),
    }
}

pub struct Config {
    pub cases_dir: PathBuf,
    pub cache_dir: PathBuf,
    pub raw_dir: PathBuf,
    pub model: String,
    /// Call Claude for cases whose cache is missing or stale (needs `key`).
    pub live: bool,
    pub key: String,
    /// Stop before (estimate) or during (actual) a live run that would spend more than this, in dollars.
    pub max_spend: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Status {
    Scored,
    /// No cached answer, or the request changed since it was cached; a live run would refresh it.
    NeedsLive(String),
    Error(String),
}

#[derive(Debug, Clone)]
pub struct CaseResult {
    pub suite: Suite,
    pub id: String,
    pub tuple: String,
    pub status: Status,
    pub outcomes: Vec<Outcome>,
    /// What this case cost now (0 for cache hits).
    pub spent: f64,
    /// The answer(s), for the trace file.
    pub trace: Value,
}

impl CaseResult {
    pub fn passed(&self) -> bool {
        self.status == Status::Scored && self.outcomes.iter().all(|o| o.pass)
    }
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Entry {
    fingerprint: String,
    as_shot: Option<(f32, f32)>,
    #[serde(default)]
    aspect: Option<f32>,
    stats: Option<PreviewStats>,
    response: Value,
}

fn fingerprint(body: &Value) -> String {
    let mut h = Sha256::new();
    h.update(serde_json::to_vec(body).unwrap_or_default());
    h.finalize().iter().map(|b| format!("{b:02x}")).collect()
}

/// Rough cost of one uncached request, from the measured stage-3 baselines scaled by model price.
pub fn estimate(suite: Suite, model: &str) -> f64 {
    let ratio = pe_assist::prices(model).0 / pe_assist::prices(pe_assist::DEFAULT_MODEL).0;
    match suite {
        Suite::Describe | Suite::Selection => 0.024 * ratio,
        Suite::Coach => 0.027 * ratio,
        Suite::Collections => 0.012 * ratio,
    }
}

struct Runner<'a> {
    cfg: &'a Config,
    spent: f64,
}

/// The decoded photo for live calls: preview JPEG (with the selection outlined, as the app sends it),
/// its statistics and the camera's white balance.
struct Photo {
    jpeg: Vec<u8>,
    stats: PreviewStats,
    as_shot: Option<(f32, f32)>,
    /// Width / height of the preview.
    aspect: Option<f32>,
}

impl Runner<'_> {
    fn entry_path(&self, suite: Suite, id: &str, turn: usize) -> PathBuf {
        self.cfg
            .cache_dir
            .join(suite.name())
            .join(format!("{id}-t{turn}.json"))
    }

    fn load(&self, p: &Path) -> Option<Entry> {
        serde_json::from_slice(&std::fs::read(p).ok()?).ok()
    }

    fn photo(&self, case: &PhotoCase, settings: &Settings) -> anyhow::Result<Photo> {
        let path = self.cfg.raw_dir.join(&case.photo);
        anyhow::ensure!(
            path.exists(),
            "{} is missing: run scripts/fetch-samples.sh",
            path.display()
        );
        let frame = pe_raw::decode_file(&path)?;
        let as_shot = pe_pipeline::wb::temperature_of(&frame.xyz_to_cam, frame.wb);
        let mut jpeg = pe_assist::preview_jpeg(&frame, settings)
            .ok_or_else(|| anyhow::anyhow!("couldn't render a preview"))?;
        if let Some(s) = &case.selection {
            jpeg = outline(&jpeg, s.bounds)?;
        }
        let stats = pe_assist::stats_from_jpeg(&jpeg).unwrap_or_default();
        let aspect = image::load_from_memory_with_format(&jpeg, image::ImageFormat::Jpeg)
            .ok()
            .map(|i| i.width() as f32 / i.height().max(1) as f32);
        Ok(Photo {
            jpeg,
            stats,
            as_shot,
            aspect,
        })
    }

    /// A cached answer whose fingerprint matches, or a live one (saved), or why there is none.
    fn answer(
        &mut self,
        path: &Path,
        cached: Option<&Entry>,
        fp: String,
        live_body: impl FnOnce() -> anyhow::Result<(
            Value,
            Option<PreviewStats>,
            Option<(f32, f32)>,
            Option<f32>,
        )>,
        suite: Suite,
    ) -> Result<(Value, bool), Status> {
        if let Some(e) = cached.filter(|e| e.fingerprint == fp) {
            return Ok((e.response.clone(), false));
        }
        let why = if cached.is_some() {
            "the request changed since it was cached"
        } else {
            "no cached answer"
        };
        if !self.cfg.live {
            return Err(Status::NeedsLive(why.into()));
        }
        if self.spent + estimate(suite, &self.cfg.model) > self.cfg.max_spend {
            return Err(Status::NeedsLive(format!(
                "{why}; stopped at the ${:.2} spend limit",
                self.cfg.max_spend
            )));
        }
        let (body, stats, as_shot, aspect) =
            live_body().map_err(|e| Status::Error(e.to_string()))?;
        let resp =
            pe_assist::post(&self.cfg.key, &body).map_err(|e| Status::Error(e.to_string()))?;
        let entry = Entry {
            fingerprint: fp,
            as_shot,
            aspect,
            stats,
            response: resp.clone(),
        };
        if let Some(dir) = path.parent() {
            let _ = std::fs::create_dir_all(dir);
        }
        let _ = std::fs::write(path, serde_json::to_vec_pretty(&entry).unwrap_or_default());
        Ok((resp, true))
    }

    fn describe_or_selection(&mut self, suite: Suite, case: &PhotoCase) -> CaseResult {
        let settings = Settings::default();
        let selection = case.selection.as_ref().map(|s| Selection {
            bounds: Rect {
                left: s.bounds[0],
                top: s.bounds[1],
                right: s.bounds[2],
                bottom: s.bounds[3],
            },
            label: s.label.clone(),
        });
        let mut result = CaseResult {
            suite,
            id: case.id.clone(),
            tuple: case.tuple.clone(),
            status: Status::Scored,
            outcomes: vec![],
            spent: 0.0,
            trace: json!([]),
        };
        let mut history: Vec<Turn> = vec![];
        let mut photo: Option<Photo> = None;
        let mut as_shot = self
            .load(&self.entry_path(suite, &case.id, 0))
            .and_then(|e| e.as_shot);
        let mut turn_deltas: Vec<BTreeMap<String, f64>> = vec![];
        let mut last = None;
        for (t, prompt) in case.turns.iter().enumerate() {
            let path = self.entry_path(suite, &case.id, t);
            let cached = self.load(&path);
            if self.cfg.live && cached.is_none() && photo.is_none() {
                match self.photo(case, &settings) {
                    Ok(p) => {
                        as_shot = p.as_shot;
                        photo = Some(p);
                    }
                    Err(e) => {
                        result.status = Status::Error(e.to_string());
                        return result;
                    }
                }
            }
            let req = Request {
                prompt: prompt.clone(),
                settings: settings.clone(),
                as_shot_temperature: as_shot.map(|a| a.0),
                as_shot_tint: as_shot.map(|a| a.1),
                model: self.cfg.model.clone(),
                history: history.clone(),
                selection: selection.clone(),
                preview_aspect: None,
            };
            let fp = fingerprint(&pe_assist::body(&req, None));
            let needs_photo = photo.is_none();
            let raw_dir = self.cfg.raw_dir.clone();
            let live = || -> anyhow::Result<_> {
                let p = if needs_photo {
                    Some(self_photo(&raw_dir, case, &settings)?)
                } else {
                    None
                };
                let p = p
                    .as_ref()
                    .or(photo.as_ref())
                    .ok_or_else(|| anyhow::anyhow!("no photo"))?;
                Ok((
                    pe_assist::body(&req, Some(&p.jpeg)),
                    Some(p.stats),
                    p.as_shot,
                    p.aspect,
                ))
            };
            let resp = match self.answer(&path, cached.as_ref(), fp, live, suite) {
                Ok((r, fresh)) => {
                    if fresh {
                        let c = pe_assist::parse(&req, &r)
                            .map(|p| p.cost_usd)
                            .unwrap_or(0.0);
                        self.spent += c;
                        result.spent += c;
                    }
                    r
                }
                Err(s) => {
                    result.status = s;
                    return result;
                }
            };
            // The preview's shape, for exact named crop ratios (not part of the request Claude sees).
            let req = Request {
                preview_aspect: self.load(&path).and_then(|e| e.aspect),
                ..req
            };
            let p = match pe_assist::parse(&req, &resp) {
                Ok(p) => p,
                Err(e) => {
                    result.status = Status::Error(e.to_string());
                    return result;
                }
            };
            turn_deltas.push(
                p.changes
                    .iter()
                    .map(|c| (c.key.clone(), (c.to - c.from) as f64))
                    .collect(),
            );
            history.push(Turn {
                prompt: prompt.clone(),
                explanation: p.explanation.clone(),
                changes: p
                    .changes
                    .iter()
                    .map(|c| TurnChange {
                        key: c.key.clone(),
                        to: c.to,
                    })
                    .collect(),
            });
            result
                .trace
                .as_array_mut()
                .unwrap()
                .push(serde_json::to_value(&p).unwrap_or_default());
            last = Some(p);
        }
        let Some(p) = last else {
            result.status = Status::Error("no turns".into());
            return result;
        };
        let deltas = turn_deltas.last().cloned().unwrap_or_default();
        let e = &case.expect;
        result.outcomes.push(Outcome {
            check: "parsed".into(),
            pass: true,
            detail: String::new(),
        });
        // Checks every answer gets, from the review (FAILURES.md F5, F6).
        let mut changed: Vec<String> = turn_deltas.iter().flat_map(|t| t.keys().cloned()).collect();
        changed.extend(p.local.iter().chain(&p.inverse).map(|c| c.key.clone()));
        result
            .outcomes
            .push(checks::check_explanation(&p.explanation, &changed));
        result
            .outcomes
            .push(checks::check_follow_ups(&p.follow_ups, case.people));
        let note_texts: Vec<String> = p.notes.iter().map(|n| n.text.clone()).collect();
        result.outcomes.push(checks::check_notes_next(&note_texts));
        if suite == Suite::Describe || e.local.is_none() && e.inverse.is_none() && e.crop.is_none()
        {
            result
                .outcomes
                .extend(checks::check_deltas(e, &deltas, &p.explanation));
        }
        if e.shrinks && turn_deltas.len() >= 2 {
            result.outcomes.push(checks::check_shrinks(
                &turn_deltas[turn_deltas.len() - 2],
                &deltas,
            ));
        }
        if suite == Suite::Selection {
            let local: BTreeMap<String, f64> = p
                .local
                .iter()
                .map(|c| (c.key.clone(), c.to as f64))
                .collect();
            let inverse: BTreeMap<String, f64> = p
                .inverse
                .iter()
                .map(|c| (c.key.clone(), c.to as f64))
                .collect();
            if let Some(l) = &e.local {
                result.outcomes.extend(
                    checks::check_deltas(l, &local, &p.explanation)
                        .into_iter()
                        .map(|o| Outcome {
                            check: format!("local: {}", o.check),
                            ..o
                        }),
                );
            }
            if let Some(i) = &e.inverse {
                result.outcomes.extend(
                    checks::check_deltas(i, &inverse, &p.explanation)
                        .into_iter()
                        .map(|o| Outcome {
                            check: format!("inverse: {}", o.check),
                            ..o
                        }),
                );
            }
            if e.global_untouched {
                let ok = p.changes.is_empty();
                result.outcomes.push(Outcome {
                    check: "global untouched".into(),
                    pass: ok,
                    detail: if ok {
                        String::new()
                    } else {
                        format!("{deltas:?}")
                    },
                });
            }
            if let (Some(c), Some(s)) = (&e.crop, &selection) {
                result
                    .outcomes
                    .extend(checks::check_crop(c, p.crop, s.bounds));
            }
        }
        result
    }

    fn coach(&mut self, case: &PhotoCase) -> CaseResult {
        let settings = Settings::default();
        let mut result = CaseResult {
            suite: Suite::Coach,
            id: case.id.clone(),
            tuple: case.tuple.clone(),
            status: Status::Scored,
            outcomes: vec![],
            spent: 0.0,
            trace: json!(null),
        };
        let path = self.entry_path(Suite::Coach, &case.id, 0);
        let cached = self.load(&path);
        let mut stats = cached.as_ref().and_then(|e| e.stats);
        let mut as_shot = cached.as_ref().and_then(|e| e.as_shot);
        let mut photo = None;
        if self.cfg.live && cached.is_none() {
            match self.photo(case, &settings) {
                Ok(p) => {
                    stats = Some(p.stats);
                    as_shot = p.as_shot;
                    photo = Some(p);
                }
                Err(e) => {
                    result.status = Status::Error(e.to_string());
                    return result;
                }
            }
        }
        let req = Request {
            prompt: String::new(),
            settings: settings.clone(),
            as_shot_temperature: as_shot.map(|a| a.0),
            as_shot_tint: as_shot.map(|a| a.1),
            model: self.cfg.model.clone(),
            history: vec![],
            selection: None,
            preview_aspect: None,
        };
        let fp = fingerprint(&pe_assist::coach_body(&req, None));
        let raw_dir = self.cfg.raw_dir.clone();
        let live = || -> anyhow::Result<_> {
            let p = match photo {
                Some(p) => p,
                None => self_photo(&raw_dir, case, &settings)?,
            };
            Ok((
                pe_assist::coach_body(&req, Some(&p.jpeg)),
                Some(p.stats),
                p.as_shot,
                p.aspect,
            ))
        };
        let resp = match self.answer(&path, cached.as_ref(), fp, live, Suite::Coach) {
            Ok((r, fresh)) => {
                if fresh {
                    stats = self.load(&path).and_then(|e| e.stats);
                    let c = pe_assist::parse_coach(&req, &r)
                        .map(|c| c.proposal.cost_usd)
                        .unwrap_or(0.0);
                    self.spent += c;
                    result.spent = c;
                }
                r
            }
            Err(s) => {
                result.status = s;
                return result;
            }
        };
        let mut c = match pe_assist::parse_coach(&req, &resp) {
            Ok(c) => c,
            Err(e) => {
                result.status = Status::Error(e.to_string());
                return result;
            }
        };
        let st = stats.unwrap_or_default();
        pe_assist::place_clipping(&mut c.observations, &st);
        let allowed = pe_assist::allowed(&settings);
        let mut sections: Vec<&str> = allowed.iter().map(|p| p.section).collect();
        sections.dedup();
        result.outcomes.push(Outcome {
            check: "parsed".into(),
            pass: true,
            detail: String::new(),
        });
        result
            .outcomes
            .extend(checks::check_coach(&c.observations, &st, &sections));
        let deltas: BTreeMap<String, f64> = c
            .proposal
            .changes
            .iter()
            .map(|x| (x.key.clone(), (x.to - x.from) as f64))
            .collect();
        result.outcomes.extend(checks::check_deltas(
            &case.expect,
            &deltas,
            &c.proposal.explanation,
        ));
        result
            .outcomes
            .push(checks::check_coach_temperature(&st, &deltas));
        result.trace = serde_json::to_value(&c).unwrap_or_default();
        result
    }

    fn collection(&mut self, case: &CollectionCase) -> CaseResult {
        let mut result = CaseResult {
            suite: Suite::Collections,
            id: case.id.clone(),
            tuple: String::new(),
            status: Status::Scored,
            outcomes: vec![],
            spent: 0.0,
            trace: json!(null),
        };
        let path = self.entry_path(Suite::Collections, &case.id, 0);
        let cached = self.load(&path);
        let body = pe_assist::rules_body(&case.text, &vocabulary(), TODAY, &self.cfg.model);
        let fp = fingerprint(&body);
        let resp = match self.answer(
            &path,
            cached.as_ref(),
            fp,
            || Ok((body.clone(), None, None, None)),
            Suite::Collections,
        ) {
            Ok((r, fresh)) => {
                if fresh {
                    let c = pe_assist::parse_rules(&self.cfg.model, &r)
                        .map(|a| a.cost_usd)
                        .unwrap_or(0.0);
                    self.spent += c;
                    result.spent = c;
                }
                r
            }
            Err(s) => {
                result.status = s;
                return result;
            }
        };
        match pe_assist::parse_rules(&self.cfg.model, &resp) {
            Ok(a) => {
                result.outcomes.push(Outcome {
                    check: "parsed".into(),
                    pass: true,
                    detail: String::new(),
                });
                result.outcomes.push(Outcome {
                    check: "named".into(),
                    pass: !a.name.is_empty(),
                    detail: String::new(),
                });
                result
                    .outcomes
                    .extend(checks::check_rules(&case.expect, &a.rules));
                result.trace = json!({"name": a.name, "rules": a.rules});
            }
            Err(e) => result.status = Status::Error(e.to_string()),
        }
        result
    }
}

fn self_photo(raw_dir: &Path, case: &PhotoCase, settings: &Settings) -> anyhow::Result<Photo> {
    let r = Runner {
        cfg: &Config {
            cases_dir: PathBuf::new(),
            cache_dir: PathBuf::new(),
            raw_dir: raw_dir.to_path_buf(),
            model: String::new(),
            live: false,
            key: String::new(),
            max_spend: 0.0,
        },
        spent: 0.0,
    };
    r.photo(case, settings)
}

/// Draw the selection's box on the preview, as the app does on the copy it sends.
fn outline(jpeg: &[u8], b: [f32; 4]) -> anyhow::Result<Vec<u8>> {
    let mut img = image::load_from_memory_with_format(jpeg, image::ImageFormat::Jpeg)?.to_rgb8();
    let (w, h) = (img.width() as f32, img.height() as f32);
    let (x0, y0) = ((b[0] * w) as u32, (b[1] * h) as u32);
    let (x1, y1) = (
        ((b[2] * w) as u32).min(img.width() - 1),
        ((b[3] * h) as u32).min(img.height() - 1),
    );
    let amber = image::Rgb([255u8, 138, 43]);
    for t in 0..2 {
        for x in x0..=x1 {
            img.put_pixel(x, (y0 + t).min(y1), amber);
            img.put_pixel(x, y1.saturating_sub(t).max(y0), amber);
        }
        for y in y0..=y1 {
            img.put_pixel((x0 + t).min(x1), y, amber);
            img.put_pixel(x1.saturating_sub(t).max(x0), y, amber);
        }
    }
    let mut out = std::io::Cursor::new(Vec::new());
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 85).encode_image(&img)?;
    Ok(out.into_inner())
}

/// How many requests a live run would make and roughly what it would cost: a free dry replay finds the
/// cases with no cached answer *or* a stale one (a prompt change makes every case stale), and each such
/// case is counted with all its turns, since a follow-up's request depends on the turn before.
pub fn plan(cfg: &Config, suites: &[Suite]) -> anyhow::Result<(usize, f64)> {
    let dry = Config {
        cases_dir: cfg.cases_dir.clone(),
        cache_dir: cfg.cache_dir.clone(),
        raw_dir: cfg.raw_dir.clone(),
        model: cfg.model.clone(),
        live: false,
        key: String::new(),
        max_spend: 0.0,
    };
    let (results, _) = run(&dry, suites)?;
    let mut turns: BTreeMap<(Suite, String), usize> = BTreeMap::new();
    for &s in suites {
        match s {
            Suite::Collections | Suite::Coach => {}
            _ => {
                for c in cases::photo_cases(&cfg.cases_dir, s)? {
                    turns.insert((s, c.id.clone()), c.turns.len().max(1));
                }
            }
        }
    }
    let (mut n, mut cost) = (0, 0.0);
    for r in results
        .iter()
        .filter(|r| matches!(r.status, Status::NeedsLive(_)))
    {
        let calls = turns.get(&(r.suite, r.id.clone())).copied().unwrap_or(1);
        n += calls;
        cost += calls as f64 * estimate(r.suite, &cfg.model);
    }
    Ok((n, cost))
}

/// Run the suites; returns one result per case.
pub fn run(cfg: &Config, suites: &[Suite]) -> anyhow::Result<(Vec<CaseResult>, f64)> {
    let mut r = Runner { cfg, spent: 0.0 };
    let mut out = Vec::new();
    for &s in suites {
        match s {
            Suite::Collections => {
                for c in cases::collection_cases(&cfg.cases_dir)? {
                    out.push(r.collection(&c));
                }
            }
            Suite::Coach => {
                for c in cases::photo_cases(&cfg.cases_dir, s)? {
                    out.push(r.coach(&c));
                }
            }
            _ => {
                for c in cases::photo_cases(&cfg.cases_dir, s)? {
                    out.push(r.describe_or_selection(s, &c));
                }
            }
        }
    }
    Ok((out, r.spent))
}

/// A Markdown summary: pass rates per suite and per check, then each failure.
pub fn report(results: &[CaseResult], spent: f64, model: &str) -> String {
    let mut s = format!("# Assist evals\n\nModel: `{model}` · spent this run: ${spent:.3}\n\n| Suite | Cases | Passed | Needs a live run | Errors |\n|---|---|---|---|---|\n");
    for suite in Suite::ALL {
        let rs: Vec<&CaseResult> = results.iter().filter(|r| r.suite == suite).collect();
        if rs.is_empty() {
            continue;
        }
        let passed = rs.iter().filter(|r| r.passed()).count();
        let needs = rs
            .iter()
            .filter(|r| matches!(r.status, Status::NeedsLive(_)))
            .count();
        let errors = rs
            .iter()
            .filter(|r| matches!(r.status, Status::Error(_)))
            .count();
        s += &format!(
            "| {} | {} | {} | {} | {} |\n",
            suite.name(),
            rs.len(),
            passed,
            needs,
            errors
        );
    }
    let mut by_check: BTreeMap<String, (usize, usize)> = BTreeMap::new();
    for r in results {
        for o in &r.outcomes {
            let e = by_check
                .entry(format!("{} · {}", r.suite.name(), o.check))
                .or_default();
            e.1 += 1;
            if o.pass {
                e.0 += 1;
            }
        }
    }
    s += "\n## By check\n\n| Check | Pass |\n|---|---|\n";
    for (k, (p, n)) in &by_check {
        s += &format!("| {k} | {p}/{n} |\n");
    }
    s += "\n## Failures\n\n";
    let mut any = false;
    for r in results {
        match &r.status {
            Status::Scored => {
                for o in r.outcomes.iter().filter(|o| !o.pass) {
                    any = true;
                    s += &format!("- **{}** ({}) · {}: {}\n", r.id, r.tuple, o.check, o.detail);
                }
            }
            Status::Error(e) => {
                any = true;
                s += &format!("- **{}** · error: {e}\n", r.id);
            }
            Status::NeedsLive(_) => {}
        }
    }
    if !any {
        s += "None.\n";
    }
    s
}

/// For review (error-discovery): a before and after preview per photo case, from the cached answers.
/// The after applies the last answer's slider changes and, for selections, its masks on a soft ellipse
/// filling the box; the selection (amber) and any suggested crop (white) are drawn on. Also writes
/// `visible.json`: how different each after looks (`mean_difference`). Writes `<id>-before.jpg` and
/// `<id>-after.jpg` into `out` and returns how many cases it rendered. Needs `fixtures/raw`.
pub fn previews(cfg: &Config, out: &Path) -> anyhow::Result<usize> {
    std::fs::create_dir_all(out)?;
    let dry = Config {
        live: false,
        key: String::new(),
        max_spend: 0.0,
        cases_dir: cfg.cases_dir.clone(),
        cache_dir: cfg.cache_dir.clone(),
        raw_dir: cfg.raw_dir.clone(),
        model: cfg.model.clone(),
    };
    let _ = dry;
    // The run's own answers (its traces.jsonl), so the images always match what was reviewed; the
    // cache may hold newer answers by now.
    let run_dir = out
        .parent()
        .ok_or_else(|| anyhow::anyhow!("previews go in <run>/img"))?;
    let traces = std::fs::read_to_string(run_dir.join("traces.jsonl"))?;
    let results: Vec<(Suite, String, Value)> = traces
        .lines()
        .filter_map(|l| serde_json::from_str::<Value>(l).ok())
        .filter(|t| t["status"] == "Scored")
        .filter_map(|t| {
            let suite = Suite::parse(t["suite"].as_str()?)?.first().copied()?;
            (suite != Suite::Collections).then(|| {
                (
                    suite,
                    t["id"].as_str().unwrap_or("").to_string(),
                    t["answer"].clone(),
                )
            })
        })
        .collect();
    let mut all: Vec<PhotoCase> = vec![];
    for s in [Suite::Describe, Suite::Selection, Suite::Coach] {
        all.extend(cases::photo_cases(&cfg.cases_dir, s)?);
    }
    let mut n = 0;
    let mut visible: Vec<Value> = vec![];
    for (suite, id, trace) in &results {
        let Some(case) = all.iter().find(|c| &c.id == id) else {
            continue;
        };
        let path = cfg.raw_dir.join(&case.photo);
        let frame = pe_raw::decode_file(&path)?;
        let last = last_answer(trace);
        let (before, mut after) = render_pair(&frame, case, trace, &cfg.model, false)?;
        let whole = mean_difference(&before, &after, None)?;
        let inside = case
            .selection
            .as_ref()
            .map(|s| mean_difference(&before, &after, Some(s.bounds)))
            .transpose()?;
        let need = min_visible(case, *suite);
        let shown = inside.unwrap_or(whole);
        visible.push(
            json!({"id": case.id, "whole": whole, "selection": inside, "needs": need,
                            "tooSubtle": need.is_some_and(|n| shown < n)}),
        );
        if let Some(s) = &case.selection {
            after = outline(&after, s.bounds)?;
            if let Some(c) = last
                .as_ref()
                .and_then(|p| serde_json::from_value::<Rect>(p["crop"].clone()).ok())
            {
                after =
                    outline_colour(&after, [c.left, c.top, c.right, c.bottom], [255, 255, 255])?;
            }
        }
        std::fs::write(out.join(format!("{}-before.jpg", case.id)), before)?;
        std::fs::write(out.join(format!("{}-after.jpg", case.id)), after)?;
        n += 1;
    }
    std::fs::write(
        out.join("visible.json"),
        serde_json::to_vec_pretty(&visible)?,
    )?;
    Ok(n)
}

/// How visible a describe answer's change should be (mean colour difference, `mean_difference`), by what
/// was asked; None where no change, or a smaller one, is the right answer, and for the coach and selections.
/// Fitted to the review labels (FAILURES.md F9). The second review showed the pixel measure doesn't track
/// what you see for coach and selection edits (the coach on c03 at 3.9 looked fine, c04 at 6.7 too subtle;
/// a selection at 7 still looked too subtle), so those are reported, not judged.
/// The answer a trace ends on: the last turn of a describe/selection trace, the coach's proposal.
pub(crate) fn last_answer(trace: &Value) -> Option<Value> {
    if trace.is_array() {
        trace.as_array().and_then(|a| a.last()).cloned()
    } else {
        Some(trace["proposal"].clone())
    }
}

/// Before and after previews of a saved answer on its photo (no outlines drawn).
pub(crate) fn render_pair(
    frame: &pe_raw::RawFrame,
    case: &PhotoCase,
    trace: &Value,
    model: &str,
    all_turns: bool,
) -> anyhow::Result<(Vec<u8>, Vec<u8>)> {
    let as_shot = pe_pipeline::wb::temperature_of(&frame.xyz_to_cam, frame.wb);
    let req = Request {
        prompt: String::new(),
        settings: Settings::default(),
        as_shot_temperature: as_shot.map(|a| a.0),
        as_shot_tint: as_shot.map(|a| a.1),
        model: model.to_string(),
        history: vec![],
        selection: None,
        preview_aspect: None,
    };
    // The last answer's changes (describe/selection keep a list of turns; the coach one proposal).
    let last = last_answer(trace);
    // The last answer's changes; with `all_turns`, every turn's changes in order (a later turn's
    // value for a slider wins), so a follow-up is shown on top of the turns before it.
    let turns: Vec<Value> = if all_turns && trace.is_array() {
        trace.as_array().cloned().unwrap_or_default()
    } else {
        last.iter().cloned().collect()
    };
    let mut changes: Vec<pe_assist::Change> = vec![];
    for turn in &turns {
        for c in turn["changes"].as_array().into_iter().flatten() {
            let (Some(key), Some(from), Some(to)) =
                (c["key"].as_str(), c["from"].as_f64(), c["to"].as_f64())
            else {
                continue;
            };
            changes.retain(|x| x.key != key);
            changes.push(pe_assist::Change {
                key: key.into(),
                label: c["label"].as_str().unwrap_or("").into(),
                section: c["section"].as_str().unwrap_or("").into(),
                from: from as f32,
                to: to as f32,
            });
        }
    }
    let before = pe_assist::preview_jpeg(frame, &req.settings)
        .ok_or_else(|| anyhow::anyhow!("no preview for {}", case.id))?;
    let mut settings = pe_assist::apply(&req, &changes);
    // A selection's masks, as the app makes them for a plain box: a soft ellipse filling it (the
    // object outline isn't available here), plus its inverse for the "around it" changes.
    if let (Some(s), Some(p)) = (&case.selection, last.as_ref()) {
        let b = s.bounds;
        let shape = json!({"type": "radial", "cx": (b[0] + b[2]) / 2.0, "cy": (b[1] + b[3]) / 2.0,
                           "rx": (b[2] - b[0]) / 2.0, "ry": (b[3] - b[1]) / 2.0, "angle": 0.0, "feather": 0.5});
        let mut masks = vec![];
        for (field, invert) in [("local", false), ("inverse", true)] {
            let adjust: serde_json::Map<String, Value> = p[field]
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(|c| Some((c["key"].as_str()?.to_string(), c["to"].clone())))
                        .collect()
                })
                .unwrap_or_default();
            if !adjust.is_empty() {
                masks.push(json!({"id": format!("eval-{field}"), "name": field, "enabled": true, "amount": 100.0,
                                  "components": [{"mode": "add", "invert": invert, "shape": shape}], "adjust": adjust}));
            }
        }
        if !masks.is_empty() {
            let mut v = serde_json::to_value(&settings)?;
            v["masks"] = Value::Array(masks);
            settings = serde_json::from_value(v)?;
        }
    }
    let after = pe_assist::preview_jpeg(frame, &settings)
        .ok_or_else(|| anyhow::anyhow!("no preview for {}", case.id))?;
    Ok((before, after))
}

pub fn min_visible(case: &PhotoCase, suite: Suite) -> Option<f64> {
    let t = case.tuple.as_str();
    if suite != Suite::Describe {
        return None;
    }
    if t.contains("already") || t.contains("impossible") || t.contains("followUp-less") {
        return None;
    }
    Some(if t.contains("small") {
        2.5
    } else if t.contains("vague") || t.contains("look") {
        12.0
    } else if t.contains("strong") {
        8.0
    } else {
        4.0
    })
}

/// How different two previews look: the mean of |ΔR|+|ΔG|+|ΔB| / 3 over the frame (or a box of it),
/// in 0-255 levels. About 2 is at the edge of noticing side by side; 6+ is plainly visible.
pub fn mean_difference(a: &[u8], b: &[u8], area: Option<[f32; 4]>) -> anyhow::Result<f64> {
    let a = image::load_from_memory_with_format(a, image::ImageFormat::Jpeg)?.to_rgb8();
    let b = image::load_from_memory_with_format(b, image::ImageFormat::Jpeg)?.to_rgb8();
    anyhow::ensure!(a.dimensions() == b.dimensions(), "previews differ in size");
    let (w, h) = (a.width() as f32, a.height() as f32);
    let [l, t, r, bt] = area.unwrap_or([0.0, 0.0, 1.0, 1.0]);
    let (x0, y0, x1, y1) = (
        (l * w) as u32,
        (t * h) as u32,
        ((r * w) as u32).min(a.width()),
        ((bt * h) as u32).min(a.height()),
    );
    let (mut sum, mut n) = (0f64, 0u64);
    for y in y0..y1 {
        for x in x0..x1 {
            let (p, q) = (a.get_pixel(x, y).0, b.get_pixel(x, y).0);
            sum += (0..3)
                .map(|i| (p[i] as f64 - q[i] as f64).abs())
                .sum::<f64>()
                / 3.0;
            n += 1;
        }
    }
    Ok(if n == 0 { 0.0 } else { sum / n as f64 })
}

fn outline_colour(jpeg: &[u8], b: [f32; 4], rgb: [u8; 3]) -> anyhow::Result<Vec<u8>> {
    let mut img = image::load_from_memory_with_format(jpeg, image::ImageFormat::Jpeg)?.to_rgb8();
    let (w, h) = (img.width() as f32, img.height() as f32);
    let (x0, y0) = ((b[0] * w) as u32, (b[1] * h) as u32);
    let (x1, y1) = (
        ((b[2] * w) as u32).min(img.width() - 1),
        ((b[3] * h) as u32).min(img.height() - 1),
    );
    let c = image::Rgb(rgb);
    for t in 0..2 {
        for x in x0..=x1 {
            img.put_pixel(x, (y0 + t).min(y1), c);
            img.put_pixel(x, y1.saturating_sub(t).max(y0), c);
        }
        for y in y0..=y1 {
            img.put_pixel((x0 + t).min(x1), y, c);
            img.put_pixel(x1.saturating_sub(t).max(x0), y, c);
        }
    }
    let mut out = std::io::Cursor::new(Vec::new());
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 85).encode_image(&img)?;
    Ok(out.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn repo() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
    }

    /// Replays the committed cache with no key and no network. Cases whose request changed since they
    /// were cached report "needs a live run" rather than failing; scored cases must pass their checks
    /// unless listed in evals/known-failures.txt (failure modes being worked on).
    #[test]
    fn cached_answers_still_pass() {
        let cfg = Config {
            cases_dir: repo().join("evals/cases"),
            cache_dir: repo().join("evals/cache"),
            raw_dir: repo().join("fixtures/raw"),
            model: std::env::var("PE_EVAL_MODEL").unwrap_or_else(|_| "claude-sonnet-5-5".into()),
            live: false,
            key: String::new(),
            max_spend: 0.0,
        };
        let (results, spent) = run(&cfg, &Suite::ALL).unwrap();
        assert_eq!(spent, 0.0);
        let known =
            std::fs::read_to_string(repo().join("evals/known-failures.txt")).unwrap_or_default();
        let unexpected: Vec<String> = results
            .iter()
            .filter(|r| {
                r.status == Status::Scored
                    && !r.passed()
                    && !known
                        .lines()
                        .any(|l| l.split_whitespace().next() == Some(r.id.as_str()))
            })
            .map(|r| r.id.clone())
            .collect();
        assert!(
            unexpected.is_empty(),
            "failing cases: {unexpected:?}\n{}",
            report(&results, 0.0, &cfg.model)
        );
        let errors: Vec<&CaseResult> = results
            .iter()
            .filter(|r| matches!(r.status, Status::Error(_)))
            .collect();
        assert!(
            errors.is_empty(),
            "{:?}",
            errors
                .iter()
                .map(|r| (&r.id, &r.status))
                .collect::<Vec<_>>()
        );
    }

    #[test]
    fn every_case_file_parses() {
        let dir = repo().join("evals/cases");
        for s in [Suite::Describe, Suite::Selection, Suite::Coach] {
            assert!(!cases::photo_cases(&dir, s).unwrap().is_empty());
        }
        assert!(!cases::collection_cases(&dir).unwrap().is_empty());
    }
}
