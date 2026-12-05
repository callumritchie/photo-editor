//! Assist: ask Claude for edits and get back slider changes, never pixels.
//!
//! "Describe an edit" sends a small preview, the photo's current settings and the list of sliders
//! Claude may move (with their ranges) to the Claude Messages API, and asks for JSON that a schema
//! constrains to `{changes: [{key, value}], explanation}`. Every change is then checked here: unknown
//! keys are dropped, values are clamped to the slider's range, and values equal to the current one
//! are left out. What comes back is a [`Proposal`] the app shows on the sliders for the user to
//! accept or reject; nothing is applied by this crate.
//!
//! The key is the user's own (bring your own key). Requests are raw HTTPS: Rust has no official
//! Anthropic SDK. The request shape (version header, `output_config.format`, server-side fallbacks)
//! follows the API reference current in November 2026.

use base64::Engine;
use pe_develop::{mask_params, params, temperature_spec, tint_spec, Group, ParamSpec};
use pe_pipeline::settings::{Treatment, WhiteBalance};
use pe_pipeline::Settings;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

pub const API_URL: &str = "https://api.anthropic.com/v1/messages";
pub const API_VERSION: &str = "2026-10-21";
pub const DEFAULT_MODEL: &str = "claude-opus-5-5";

#[derive(Debug, thiserror::Error)]
pub enum AssistError {
    #[error("no Claude API key")]
    NoKey,
    #[error("can't reach Claude: {0}")]
    Network(String),
    /// HTTP error from the API, with its message.
    #[error("Claude returned {status}: {message}")]
    Api { status: u16, message: String },
    #[error("Claude declined this request")]
    Refusal,
    #[error("the answer was cut off")]
    Truncated,
    #[error("unexpected answer: {0}")]
    Invalid(String),
}

impl AssistError {
    /// A short machine-readable kind for the app ("noKey", "offline", "overloaded", ...).
    pub fn kind(&self) -> &'static str {
        match self {
            AssistError::NoKey => "noKey",
            AssistError::Network(_) => "offline",
            AssistError::Api {
                status: 401 | 403, ..
            } => "badKey",
            AssistError::Api { status: 402, .. } => "noCredit",
            AssistError::Api {
                status: 429 | 529, ..
            } => "overloaded",
            AssistError::Api { .. } => "api",
            AssistError::Refusal => "refusal",
            AssistError::Truncated | AssistError::Invalid(_) => "invalid",
        }
    }
}

/// One edit request.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Request {
    pub prompt: String,
    pub settings: Settings,
    /// The camera's white balance, so "warmer" can start from it when white balance is as shot.
    #[serde(default)]
    pub as_shot_temperature: Option<f32>,
    #[serde(default)]
    pub as_shot_tint: Option<f32>,
    #[serde(default = "default_model")]
    pub model: String,
    /// Earlier requests in this photo's thread, oldest first. A follow-up is sent as a conversation so
    /// "a bit less" knows what it refers to; the image and slider table are sent once, at the start.
    #[serde(default)]
    pub history: Vec<Turn>,
    /// Part of the photo the photographer selected to ask about (Assist v2): Claude may then also
    /// propose a mask on it, a mask on everything else, and a crop.
    #[serde(default)]
    pub selection: Option<Selection>,
    /// Width / height of the preview Claude sees, so a named crop shape ("square", "4:5") is exact in pixels.
    #[serde(default)]
    pub preview_aspect: Option<f32>,
}

/// A rectangle in fractions of the preview as sent (the displayed, cropped frame), from the top-left.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

impl Rect {
    fn width(&self) -> f32 {
        self.right - self.left
    }
    fn height(&self) -> f32 {
        self.bottom - self.top
    }
    fn centre(&self) -> (f32, f32) {
        (
            (self.left + self.right) / 2.0,
            (self.top + self.bottom) / 2.0,
        )
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Selection {
    /// The selection's bounds (it may be an object's outline inside them).
    #[serde(rename = "box")]
    pub bounds: Rect,
    /// What it is ("Object", "Face", "Box"), for the prompt.
    #[serde(default)]
    pub label: String,
}

/// A suggested local adjustment for a mask on the selection (or on the rest of the photo).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalChange {
    pub key: String,
    pub label: String,
    pub to: f32,
}

/// An earlier request in the thread and the proposal it ended with.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Turn {
    pub prompt: String,
    #[serde(default)]
    pub explanation: String,
    /// Absolute slider values, as proposed.
    #[serde(default)]
    pub changes: Vec<TurnChange>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TurnChange {
    pub key: String,
    pub to: f32,
}

fn default_model() -> String {
    DEFAULT_MODEL.into()
}

/// One proposed slider change.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Change {
    pub key: String,
    pub label: String,
    pub section: String,
    pub from: f32,
    pub to: f32,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Usage {
    #[serde(default)]
    pub input_tokens: u64,
    #[serde(default)]
    pub output_tokens: u64,
    #[serde(default)]
    pub cache_read_input_tokens: u64,
    #[serde(default)]
    pub cache_creation_input_tokens: u64,
}

/// Claude's answer, checked against the sliders.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Proposal {
    pub changes: Vec<Change>,
    pub explanation: String,
    pub model: String,
    pub cost_usd: f64,
    /// Up to three refinements Claude suggests asking next (shown as chips).
    pub follow_ups: Vec<String>,
    /// Up to three places on the photo where the change shows most (numbered markers).
    pub notes: Vec<Note>,
    /// With a selection: a new mask on it, a mask on everything else, and a crop (fractions of the
    /// preview as sent; the app composes it with the photo's crop).
    pub local: Vec<LocalChange>,
    pub inverse: Vec<LocalChange>,
    pub crop: Option<Rect>,
}

/// A place on the photo, in fractions of the preview as sent (the displayed, cropped frame), from the
/// top-left.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f32,
    pub y: f32,
}

impl Point {
    /// Claude's point if it is on the photo (it answers -1, -1 for "not about one place").
    fn checked(p: Option<Point>) -> Option<Point> {
        p.filter(|p| {
            p.x.is_finite()
                && p.y.is_finite()
                && (0.0..=1.0).contains(&p.x)
                && (0.0..=1.0).contains(&p.y)
        })
    }
}

/// A short note pinned to a place on the photo.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Note {
    pub text: String,
    #[serde(default)]
    pub point: Option<Point>,
}

/// Notes with a place on the photo, at most three.
fn clean_notes(raw: Vec<Note>) -> Vec<Note> {
    raw.into_iter()
        .filter_map(|n| {
            let text = n.text.trim().to_string();
            let point = Point::checked(n.point)?;
            (!text.is_empty()).then_some(Note {
                text,
                point: Some(point),
            })
        })
        .take(3)
        .collect()
}

fn point_schema() -> Value {
    json!({"type": "object", "properties": {"x": {"type": "number"}, "y": {"type": "number"}},
           "required": ["x", "y"], "additionalProperties": false})
}

/// At most three short, distinct follow-ups.
pub fn clean_follow_ups(raw: Vec<String>) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for f in raw {
        let t = f.trim().trim_end_matches('.').trim().to_string();
        if t.is_empty() || t.chars().count() > 48 || out.iter().any(|o| o.eq_ignore_ascii_case(&t))
        {
            continue;
        }
        out.push(t);
        if out.len() == 3 {
            break;
        }
    }
    out
}

/// List price per million tokens (input, output) for the models offered in Settings.
pub fn prices(model: &str) -> (f64, f64) {
    match model {
        m if m.starts_with("claude-haiku-5-5") => (0.10, 0.50),
        m if m.starts_with("claude-sonnet-5-5") => (2.0, 10.0),
        m if m.starts_with("claude-opus-5-5") => (4.0, 20.0),
        _ => (4.0, 20.0),
    }
}

/// Dollar cost of a request from its usage (cache reads at a tenth, cache writes at 1.25x input).
pub fn cost(model: &str, u: &Usage) -> f64 {
    let (i, o) = prices(model);
    (u.input_tokens as f64 * i
        + u.cache_read_input_tokens as f64 * i * 0.1
        + u.cache_creation_input_tokens as f64 * i * 1.25
        + u.output_tokens as f64 * o)
        / 1e6
}

/// The sliders Claude may move: global tone, colour, detail and effects. Not crop, geometry, lens,
/// calibration or masks (those belong to their own tools), and only those that apply to the
/// photo's treatment (colour or black and white).
pub fn allowed(settings: &Settings) -> Vec<ParamSpec> {
    let treatment = match settings.treatment {
        Treatment::Monochrome => "monochrome",
        _ => "color",
    };
    // White balance first, as in the panel.
    let mut v: Vec<ParamSpec> = vec![temperature_spec(), tint_spec()];
    v.extend(
        params()
            .iter()
            .filter(|p| {
                !matches!(
                    p.group,
                    Group::Crop
                        | Group::Transform
                        | Group::LensCorrections
                        | Group::Calibration
                        | Group::Masks
                        | Group::Processing
                ) && p.when.is_none_or(|w| w == treatment)
            })
            .cloned(),
    );
    v
}

/// JSON schema for the answer, with the selection fields when there is a selection.
fn schema_for(allowed: &[ParamSpec], selection: bool) -> Value {
    let mut s = schema(allowed);
    if selection {
        let local: Vec<String> = mask_params().into_iter().map(|p| p.key).collect();
        let list = json!({"type": "array", "items": {"type": "object",
            "properties": {"key": {"type": "string", "enum": local}, "value": {"type": "number"}},
            "required": ["key", "value"], "additionalProperties": false}});
        s["properties"]["local"] = list.clone();
        s["properties"]["inverse"] = list;
        s["properties"]["crop"] = json!({"type": "object", "properties": {
            "use": {"type": "boolean"}, "left": {"type": "number"}, "top": {"type": "number"},
            "right": {"type": "number"}, "bottom": {"type": "number"}},
            "required": ["use", "left", "top", "right", "bottom"], "additionalProperties": false});
        if let Some(r) = s["required"].as_array_mut() {
            r.extend(["local", "inverse", "crop"].map(Value::from));
        }
    }
    s
}

const SELECTION_RULES: &str = "The photographer selected part of the photo (outlined in amber in the preview) \
and the request is about it. Sliders in the table change the whole photo; for the selection use local (a new mask \
on it) and for everything else use inverse (a mask on the rest). Prefer local and inverse to the global sliders \
for this request, and leave global sliders alone unless the request is about the whole photo. Requests to \
centre it, put it in the middle, give it more or less room, or reframe around it are crops, even without the \
word \"crop\". To reframe, set \
crop.use to true and give the new crop as fractions of the preview from its top-left; keep the preview's shape \
(a crop with equal width and height fractions) unless another aspect is asked for. Otherwise crop.use is false.";

fn local_table() -> String {
    let mut t = String::from(
        "Local sliders for local and inverse (0 is no change): key | label | min | max\n",
    );
    for p in mask_params() {
        t += &format!("{} | {} | {} | {}\n", p.key, p.label, p.min, p.max);
    }
    t
}

/// JSON schema for the answer. Ranges can't go in the schema (unsupported), so they are in the
/// prompt and enforced in [`check`].
pub fn schema(allowed: &[ParamSpec]) -> Value {
    let keys: Vec<&str> = allowed.iter().map(|p| p.key.as_str()).collect();
    json!({
        "type": "object",
        "properties": {
            "changes": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {
                        "key": {"type": "string", "enum": keys},
                        "value": {"type": "number"}
                    },
                    "required": ["key", "value"],
                    "additionalProperties": false
                }
            },
            "explanation": {"type": "string"},
            "followUps": {"type": "array", "items": {"type": "string"}},
            "notes": {"type": "array", "items": {
                "type": "object",
                "properties": {"text": {"type": "string"}, "point": point_schema()},
                "required": ["text", "point"],
                "additionalProperties": false
            }}
        },
        "required": ["changes", "explanation", "followUps", "notes"],
        "additionalProperties": false
    })
}

/// Current value of a slider, with white balance read as temperature/tint even when as shot.
pub fn current(req: &Request, key: &str) -> Option<f32> {
    match key {
        // Warmth is a change from now (see `warmth_spec`).
        "warmth" => Some(0.0),
        "temperature" | "tint" => {
            let (t, n) = match req.settings.white_balance {
                WhiteBalance::Custom { temperature, tint } => (temperature, tint),
                _ => (
                    req.as_shot_temperature.unwrap_or(5500.0),
                    req.as_shot_tint.unwrap_or(0.0),
                ),
            };
            Some(if key == "temperature" { t } else { n })
        }
        _ => pe_develop::value_of(&req.settings, key),
    }
}

const SYSTEM: &str = "You are the edit assistant in Fixtone, a non-destructive raw photo editor. \
The photographer describes a change to the photo in their own words; you answer with new values for \
the editor's sliders. You never generate, paint or retouch pixels: you only move sliders.\n\n\
Rules:\n\
- Give absolute new values, not differences. Keep every value inside its range.\n\
- Change only what the request needs and leave other sliders alone, but make the change clearly visible: \
someone comparing before and after side by side should see it at a glance. Scale to the words: \"a touch\" or \
\"a little\" is gentle but still visible; no qualifier is a clear, confident change; \"pop\", \"much\", \"a lot\" or \
\"dramatic\" is bold. Restraint means not touching what the request doesn't need, never changes too small to see.\n\
- White balance is Warmth and Tint. Warmth is a change from the photo as it is now: positive makes it warmer \
(more orange and yellow), negative cooler (bluer); 0 leaves it. To remove an orange or yellow cast, use a negative \
Warmth; for a blue cast, positive. About 10 is a gentle shift, 30 a clear one, 60 or more strong. Tint: higher is \
more magenta, lower more green; when you change one, think about the other.\n\
- Look at the preview: if the request is already satisfied, return no changes.\n\
- If the request isn't something these sliders can do (removing objects, replacing the sky, changing \
the content), return no changes and say why in the explanation.\n\
- The explanation is one short sentence (at most 120 characters) in British English, saying what you changed \
and why, for example \"Warmed by 400 K and lifted the shadows; held the highlights so the sky doesn't brighten.\" \
Mention only sliders this answer changes (or an earlier change you are keeping); never describe a change you didn't make.\n\
- Offer up to three follow-ups: the next improvements you would recommend for this photo as a photographer, \
about what is actually in it (never skin tones, faces or people unless the photo shows people), each under 40 \
characters and phrased as a request (\"Keep the floor neutral\", \"Deeper reds\"). Not a tour of what the app can do. \
Don't offer \"subtler\" or \"stronger\": the app has those.\n\
- Notes: up to three further improvements worth trying next, which this answer does not make, each about one \
place in the photo: one short sentence (at most 80 characters) saying what is there and what to do, written so the \
photographer can send it as their next request (\"The trees on the right are blocked up; lift their shadows\"). \
Never describe a change this answer already makes. Give a point: x and y as fractions of the image from its \
top-left corner, 0 to 1. Put the point on a clear, open part of the thing the note names, never on an object in \
front of it: for a large surface (a wall, a worktop, the sky) the middle of a plain patch of it, away from fixtures, \
cables or branches crossing it; for a small object, its centre. Return none when nothing more is worth doing.\n\
- In a conversation, every answer is the complete proposal measured from the current values in the slider table, \
not a change on top of your previous answer: repeat earlier changes you still want. If a follow-up needs \
nothing new (\"keep the skin natural\" when the earlier change already does), repeat the previous changes \
unchanged rather than returning none; return none only when asked to undo everything.";

/// Mireds per unit of Warmth: +10 is about 15 mired warmer (some 200 K at 3700 K, 450 K at 5500 K).
pub const MIRED_PER_WARMTH: f32 = 1.5;

/// White balance offered to Claude as Warmth: a change from now where + is warmer. Given Kelvin, Claude
/// kept reading it as the colour of the light ("cooled from 3745 K to 5200 K") and moved it the wrong
/// way (evals: FAILURES.md, F1); a direction-of-effect control can't be misread that way.
pub fn warmth_spec() -> ParamSpec {
    ParamSpec {
        key: "warmth".into(),
        label: "Warmth".into(),
        min: -100.0,
        max: 100.0,
        step: 1.0,
        default: 0.0,
        precision: 0,
        ..temperature_spec()
    }
}

/// The sliders shown to Claude: as `allowed`, with Temperature replaced by Warmth.
pub fn offered(settings: &Settings) -> Vec<ParamSpec> {
    allowed(settings)
        .into_iter()
        .map(|p| {
            if p.key == "temperature" {
                warmth_spec()
            } else {
                p
            }
        })
        .collect()
}

/// The temperature a Warmth value gives, from the photo's current one.
pub fn warmth_to_temperature(req: &Request, warmth: f32) -> f32 {
    let t0 = current(req, "temperature").unwrap_or(5500.0).max(1.0);
    let m = 1e6 / t0 - warmth.clamp(-100.0, 100.0) * MIRED_PER_WARMTH;
    (1e6 / m.max(1.0)).clamp(2000.0, 25000.0)
}

/// The Warmth a temperature amounts to, from the photo's current one (for history turns).
pub fn temperature_to_warmth(req: &Request, temperature: f32) -> f32 {
    let t0 = current(req, "temperature").unwrap_or(5500.0).max(1.0);
    ((1e6 / t0 - 1e6 / temperature.max(1.0)) / MIRED_PER_WARMTH).round()
}

fn slider_table(allowed: &[ParamSpec], req: &Request) -> String {
    let mut s = String::from("key | label | section | min | max | default | current\n");
    for p in allowed {
        let cur = current(req, &p.key).unwrap_or(p.default);
        // Spell out the white-balance directions where Claude reads the numbers (FAILURES.md, F1).
        let label = match p.key.as_str() {
            "warmth" => format!("{} (+ warmer, − cooler; 0 = as now)", p.label),
            "tint" => format!("{} (higher = more magenta)", p.label),
            _ => p.label.clone(),
        };
        s += &format!(
            "{} | {} | {} | {} | {} | {} | {}\n",
            p.key, label, p.section, p.min, p.max, p.default, cur
        );
    }
    s
}

/// The request body (no network), so it can be tested and inspected.
pub fn body(req: &Request, jpeg: Option<&[u8]>) -> Value {
    let allowed = offered(&req.settings);
    let mut content = Vec::new();
    if let Some(j) = jpeg {
        content.push(json!({
            "type": "image",
            "source": {
                "type": "base64",
                "media_type": "image/jpeg",
                "data": base64::engine::general_purpose::STANDARD.encode(j)
            }
        }));
    }
    let table = format!(
        "Sliders (current values are this photo's):\n{}",
        slider_table(&allowed, req)
    );
    let first = req
        .history
        .first()
        .map_or(req.prompt.trim(), |t| t.prompt.trim());
    let selection = req.selection.as_ref().map_or(String::new(), |s| {
        let b = &s.bounds;
        format!(
            "\n{}\n{}Selection: {}, inside the box left {:.2}, top {:.2}, right {:.2}, bottom {:.2}.\n",
            SELECTION_RULES,
            local_table(),
            if s.label.is_empty() { "an area" } else { &s.label },
            b.left, b.top, b.right, b.bottom
        )
    });
    content.push(json!({"type": "text", "text": format!("{table}{selection}\nRequest: {first}")}));
    let mut messages = Vec::new();
    if req.history.is_empty() {
        messages.push(json!({"role": "user", "content": content}));
    } else {
        // The image and table are the long, stable prefix: cache them for the follow-ups.
        if let Some(last) = content.last_mut() {
            last["cache_control"] = json!({"type": "ephemeral"});
        }
        messages.push(json!({"role": "user", "content": content}));
        for (i, t) in req.history.iter().enumerate() {
            let answer = json!({
                "changes": t.changes.iter().map(|c| if c.key == "temperature" {
                    json!({"key": "warmth", "value": temperature_to_warmth(req, c.to)})
                } else {
                    json!({"key": c.key, "value": c.to})
                }).collect::<Vec<_>>(),
                "explanation": t.explanation,
                "followUps": [],
                "notes": [],
                "local": [],
                "inverse": [],
                "crop": {"use": false, "left": 0, "top": 0, "right": 1, "bottom": 1}
            });
            messages.push(json!({"role": "assistant", "content": [{"type": "text", "text": answer.to_string()}]}));
            let next = match req.history.get(i + 1) {
                Some(n) => format!("Request: {}", n.prompt.trim()),
                None => format!(
                    "Follow-up: {}\nAnswer with the complete proposal from the current values in the table.",
                    req.prompt.trim()
                ),
            };
            messages.push(json!({"role": "user", "content": [{"type": "text", "text": next}]}));
        }
    }
    json!({
        "model": req.model,
        "max_tokens": 16000,
        "system": [{"type": "text", "text": SYSTEM, "cache_control": {"type": "ephemeral"}}],
        "messages": messages,
        "output_config": {
            "effort": "low",
            "format": {"type": "json_schema", "schema": schema_for(&allowed, req.selection.is_some())}
        },
        "fallbacks": "default"
    })
}

#[derive(Deserialize)]
struct Answer {
    changes: Vec<RawChange>,
    explanation: String,
    #[serde(default, rename = "followUps")]
    follow_ups: Vec<String>,
    #[serde(default)]
    notes: Vec<Note>,
    #[serde(default)]
    local: Vec<RawChange>,
    #[serde(default)]
    inverse: Vec<RawChange>,
    #[serde(default)]
    crop: Option<RawCrop>,
}

#[derive(Deserialize)]
struct RawCrop {
    #[serde(rename = "use")]
    on: bool,
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
}

/// Local changes: known mask keys only, clamped, no-ops dropped, last value wins, in panel order.
pub fn check_local(changes: &[(String, f32)]) -> Vec<LocalChange> {
    let mut out = Vec::new();
    for p in mask_params() {
        let Some(&(_, v)) = changes.iter().rev().find(|(k, _)| *k == p.key) else {
            continue;
        };
        let step = if p.step > 0.0 { p.step } else { 0.01 };
        if !v.is_finite() || v.abs() < step / 2.0 {
            continue;
        }
        out.push(LocalChange {
            key: p.key.clone(),
            label: p.label.clone(),
            to: v.clamp(p.min, p.max),
        });
    }
    out
}

/// A crop inside the preview, at least a fifth of it each way. Unless the request names a shape it keeps
/// the preview's (equal width and height fractions); asked to centre, it is centred on the selection.
pub fn check_crop(req: &Request, left: f32, top: f32, right: f32, bottom: f32) -> Option<Rect> {
    if ![left, top, right, bottom].iter().all(|v| v.is_finite()) {
        return None;
    }
    let p = req.prompt.to_lowercase();
    // A named ratio is exact in pixels when we know the preview's shape (evals: FAILURES.md, F8).
    let ratio = [
        ("square", 1.0),
        ("1:1", 1.0),
        ("4:5", 0.8),
        ("5:4", 1.25),
        ("3:2", 1.5),
        ("2:3", 2.0 / 3.0),
        ("16:9", 16.0 / 9.0),
        ("9:16", 9.0 / 16.0),
    ]
    .iter()
    .find(|(w, _)| p.contains(w))
    .map(|(_, r)| *r as f32);
    let names_shape = ratio.is_some()
        || ["portrait", "landscape", "aspect", "panoram"]
            .iter()
            .any(|w| p.contains(w));
    let centre = ["centre", "center", "middle"].iter().any(|w| p.contains(w));
    let r = Rect {
        left: left.min(right).clamp(0.0, 1.0),
        top: top.min(bottom).clamp(0.0, 1.0),
        right: right.max(left).clamp(0.0, 1.0),
        bottom: bottom.max(top).clamp(0.0, 1.0),
    };
    let (mut cx, mut cy) = r.centre();
    if centre {
        if let Some(s) = &req.selection {
            (cx, cy) = s.bounds.centre();
        }
    }
    let (mut w, mut h) = (r.width().max(0.2), r.height().max(0.2));
    // Big enough to hold the selection with a little room (F4).
    let (sw, sh) = req.selection.as_ref().map_or((0.0, 0.0), |s| {
        (s.bounds.width() * 1.05, s.bounds.height() * 1.05)
    });
    let need = sw.max(sh).clamp(0.2, 1.0);
    if let (Some(ratio), Some(aspect)) = (ratio, req.preview_aspect.filter(|a| *a > 0.0)) {
        // Width / height in fractions that gives the ratio in pixels; sized from Claude's height, grown to
        // hold the selection, then scaled down to fit the frame.
        let rf = ratio / aspect;
        h = h.max(sh).max(sw / rf);
        w = h * rf;
        let k = (1.0 / w).min(1.0 / h).min(1.0);
        (w, h) = (w * k, h * k);
    } else if !names_shape {
        // The preview's shape from the crop's shorter side (Claude often trims only two edges), grown to
        // hold the selection.
        let side = w.min(h).max(need).min(1.0);
        (w, h) = (side, side);
    }
    if centre {
        // Asked to centre: shrink until it fits centred, as long as it still holds the selection.
        let room = 2.0 * cx.min(1.0 - cx).min(cy).min(1.0 - cy);
        if room >= need && w.max(h) > room {
            let k = room / w.max(h);
            (w, h) = (w * k, h * k);
        }
    }
    // Then moved (not shrunk) back inside the photo.
    let l = (cx - w / 2.0).clamp(0.0, 1.0 - w);
    let t = (cy - h / 2.0).clamp(0.0, 1.0 - h);
    (w < 0.98 || h < 0.98).then_some(Rect {
        left: l,
        top: t,
        right: l + w,
        bottom: t + h,
    })
}

#[derive(Deserialize)]
struct RawChange {
    key: String,
    value: f32,
}

/// Check an answer against the sliders: drop unknown keys and no-ops, clamp to ranges, keep the
/// last value when a key repeats, and order changes as the panel does.
pub fn check(req: &Request, changes: &[(String, f32)]) -> Vec<Change> {
    let allowed = allowed(&req.settings);
    let mut out: Vec<Change> = Vec::new();
    // Warmth becomes a Temperature change (first, as in the panel); it wins over a Temperature value.
    let warmth = changes
        .iter()
        .rev()
        .find(|(k, _)| k == "warmth")
        .map(|(_, v)| *v)
        .filter(|v| v.is_finite());
    if let Some(w) = warmth {
        let from = current(req, "temperature").unwrap_or(5500.0);
        let to = warmth_to_temperature(req, w);
        if (to - from).abs() >= 10.0 {
            let spec = temperature_spec();
            out.push(Change {
                key: spec.key.clone(),
                label: spec.label.clone(),
                section: spec.section.to_string(),
                from,
                to,
            });
        }
    }
    for p in &allowed {
        if warmth.is_some() && p.key == "temperature" {
            continue;
        }
        let Some(&(_, v)) = changes.iter().rev().find(|(k, _)| *k == p.key) else {
            continue;
        };
        if !v.is_finite() {
            continue;
        }
        let to = v.clamp(p.min, p.max);
        let from = current(req, &p.key).unwrap_or(p.default);
        let step = if p.step > 0.0 { p.step } else { 0.01 };
        if (to - from).abs() < step / 2.0 {
            continue;
        }
        out.push(Change {
            key: p.key.clone(),
            label: p.label.clone(),
            section: p.section.to_string(),
            from,
            to,
        });
    }
    out
}

/// Read a Messages API response.
pub fn parse(req: &Request, resp: &Value) -> Result<Proposal, AssistError> {
    match resp["stop_reason"].as_str() {
        Some("refusal") => return Err(AssistError::Refusal),
        Some("max_tokens") => return Err(AssistError::Truncated),
        _ => {}
    }
    let text = resp["content"]
        .as_array()
        .and_then(|blocks| {
            blocks
                .iter()
                .find(|b| b["type"] == "text")
                .and_then(|b| b["text"].as_str())
        })
        .ok_or_else(|| AssistError::Invalid("no text in the answer".into()))?;
    let a: Answer = serde_json::from_str(text).map_err(|e| AssistError::Invalid(e.to_string()))?;
    let usage: Usage = serde_json::from_value(resp["usage"].clone()).unwrap_or_default();
    let model = resp["model"].as_str().unwrap_or(&req.model).to_string();
    let raw: Vec<(String, f32)> = a.changes.into_iter().map(|c| (c.key, c.value)).collect();
    Ok(Proposal {
        changes: check(req, &raw),
        explanation: a.explanation.trim().to_string(),
        cost_usd: cost(&model, &usage),
        model,
        follow_ups: clean_follow_ups(a.follow_ups),
        notes: clean_notes(a.notes),
        local: if req.selection.is_some() {
            check_local(
                &a.local
                    .into_iter()
                    .map(|c| (c.key, c.value))
                    .collect::<Vec<_>>(),
            )
        } else {
            vec![]
        },
        inverse: if req.selection.is_some() {
            check_local(
                &a.inverse
                    .into_iter()
                    .map(|c| (c.key, c.value))
                    .collect::<Vec<_>>(),
            )
        } else {
            vec![]
        },
        crop: a
            .crop
            .filter(|c| c.on && req.selection.is_some())
            .and_then(|c| check_crop(req, c.left, c.top, c.right, c.bottom)),
    })
}

/// Ask Claude. Blocking; call it off the main thread.
pub fn describe_edit(
    key: &str,
    req: &Request,
    jpeg: Option<&[u8]>,
) -> Result<Proposal, AssistError> {
    let v = post(key, &body(req, jpeg))?;
    parse(req, &v)
}

// ---- edit coach ---------------------------------------------------------------------------------

/// Measured facts about the preview, so observations rest on numbers rather than impressions.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PreviewStats {
    /// Share of pixels with a channel at 255 / at 0, in percent.
    pub highlight_clip_pct: f32,
    pub shadow_clip_pct: f32,
    /// The middle of the densest patch of highlight / shadow clipping (where its marker goes).
    pub highlight_clip_point: Option<Point>,
    pub shadow_clip_point: Option<Point>,
    /// Mean luma, 0-255.
    pub mean_luma: f32,
    /// Mean of (R - B) and (G - (R + B) / 2) over mid-tones, -255..255: a rough warm/cool and
    /// green/magenta lean.
    pub warm_lean: f32,
    pub green_lean: f32,
}

pub fn stats_from_jpeg(jpeg: &[u8]) -> Option<PreviewStats> {
    let img = image::load_from_memory_with_format(jpeg, image::ImageFormat::Jpeg)
        .ok()?
        .to_rgb8();
    let (w, h) = (img.width(), img.height());
    let n = (w * h) as f32;
    let (mut hi, mut lo, mut sum, mut warm, mut green, mut mids) =
        (0f32, 0f32, 0f32, 0f32, 0f32, 0f32);
    // Clipped pixels per cell of an 8 x 8 grid (count, sum of x, sum of y), to place the markers.
    let mut hi_cells = [(0f32, 0f32, 0f32); 64];
    let mut lo_cells = [(0f32, 0f32, 0f32); 64];
    for (x, y, p) in img.enumerate_pixels() {
        let [r, g, b] = p.0.map(f32::from);
        let cell = (y * 8 / h) as usize * 8 + (x * 8 / w) as usize;
        if r >= 254.0 || g >= 254.0 || b >= 254.0 {
            hi += 1.0;
            let c = &mut hi_cells[cell];
            *c = (c.0 + 1.0, c.1 + x as f32, c.2 + y as f32);
        }
        if r <= 1.0 && g <= 1.0 && b <= 1.0 {
            lo += 1.0;
            let c = &mut lo_cells[cell];
            *c = (c.0 + 1.0, c.1 + x as f32, c.2 + y as f32);
        }
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        sum += y;
        if (60.0..200.0).contains(&y) {
            warm += r - b;
            green += g - (r + b) / 2.0;
            mids += 1.0;
        }
    }
    Some(PreviewStats {
        highlight_clip_pct: hi / n * 100.0,
        shadow_clip_pct: lo / n * 100.0,
        highlight_clip_point: densest(&hi_cells, w, h),
        shadow_clip_point: densest(&lo_cells, w, h),
        mean_luma: sum / n,
        warm_lean: if mids > 0.0 { warm / mids } else { 0.0 },
        green_lean: if mids > 0.0 { green / mids } else { 0.0 },
    })
}

/// The centroid of the grid cell with the most clipped pixels.
fn densest(cells: &[(f32, f32, f32); 64], w: u32, h: u32) -> Option<Point> {
    let c = cells.iter().max_by(|a, b| a.0.total_cmp(&b.0))?;
    (c.0 > 0.0).then(|| Point {
        x: (c.1 / c.0 + 0.5) / w as f32,
        y: (c.2 / c.0 + 0.5) / h as f32,
    })
}

/// One thing the coach noticed, tied to the panel section it affects.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Observation {
    pub text: String,
    pub section: String,
    /// What the eye button shows on the photo: "highlightClipping", "shadowClipping" or "none".
    pub evidence: String,
    /// Where on the photo it is (a numbered marker); none when it isn't about one place.
    #[serde(default)]
    pub point: Option<Point>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CoachResult {
    pub observations: Vec<Observation>,
    pub proposal: Proposal,
}

const COACH_SYSTEM: &str = "You are the edit coach in Fixtone, a non-destructive raw photo editor. Look at the photo and its measured statistics and say what would most improve it, then suggest slider values that do it. You never generate or retouch pixels: you only move sliders.

Rules:
- At most three observations, most important first. Each is one plain sentence of at most 90 characters, in British English, grounded in what you see or in the statistics (quote a number when you use one).
- Tie each observation to the panel section whose sliders address it, and give its evidence: highlightClipping or shadowClipping when clipping is the point, otherwise none.
- Give each observation a point: where on the photo it is, as x and y fractions of the image from its top-left corner (0 to 1). Use -1, -1 when it is about the whole photo.
- Describe the photo as it looks, not as the numbers alone suggest. A mean luma in the 60s to 90s is normal for colourful, low-key or overcast scenes. Use tone words (dark, dim, heavy, flat, dull, muted, murky) only when a viewer would say so at a glance: not of a photo with strong colour, clear contrast or bright highlights.
- A photo that already looks good needs fewer observations: one specific observation is better than three invented ones.
- Name a colour cast only on things that should be neutral (whites, greys, skin). The colours a painting or a subject actually has are not a cast.
- Suggest absolute slider values inside their ranges; change only what your observations call for, but enough that the improvement is plain to see side by side.
- Don't judge sharpness or noise from this small preview: leave sharpening and noise reduction alone.
- Warmth is white balance as a change from now: positive is warmer (more orange), negative cooler. A warm lean or orange cast is corrected with a negative Warmth.
- If nothing stands out, return no observations and no changes.";

/// Request body for the coach (no network).
pub fn coach_body(req: &Request, jpeg: Option<&[u8]>) -> Value {
    // Sharpness and noise can't be judged from a 1024 px preview (evals: FAILURES.md, F7).
    let allowed: Vec<ParamSpec> = offered(&req.settings)
        .into_iter()
        .filter(|p| !matches!(p.group, Group::Sharpening | Group::NoiseReduction))
        .collect();
    let mut sections: Vec<&str> = Vec::new();
    for p in &allowed {
        if !sections.contains(&p.section) {
            sections.push(p.section);
        }
    }
    let stats = jpeg.and_then(stats_from_jpeg).unwrap_or_default();
    let mut content = Vec::new();
    if let Some(j) = jpeg {
        content.push(
            json!({"type": "image", "source": {"type": "base64", "media_type": "image/jpeg",
            "data": base64::engine::general_purpose::STANDARD.encode(j)}}),
        );
    }
    content.push(json!({"type": "text", "text": format!(
        "Statistics of this preview: highlights clipped {:.1}% of pixels, shadows clipped {:.1}%, mean luma {:.0}/255, warm lean {:+.1} ({}), green lean {:+.1}.\n\nSliders (current values are this photo's):\n{}\nWhat would improve this photo?",
        stats.highlight_clip_pct, stats.shadow_clip_pct, stats.mean_luma, stats.warm_lean,
        // The direction next to the number: Claude read "warm" and raised Temperature (FAILURES.md, F1).
        if stats.warm_lean > 15.0 { "an orange cast: a negative Warmth corrects it" }
        else if stats.warm_lean < -15.0 { "a blue cast: a positive Warmth corrects it" }
        else { "neutral" },
        stats.green_lean,
        slider_table(&allowed, req))}));
    let keys: Vec<&str> = allowed.iter().map(|p| p.key.as_str()).collect();
    let schema = json!({
        "type": "object",
        "properties": {
            "observations": {"type": "array", "items": {"type": "object", "properties": {
                "text": {"type": "string"},
                "section": {"type": "string", "enum": sections},
                "evidence": {"type": "string", "enum": ["highlightClipping", "shadowClipping", "none"]},
                "point": point_schema()
            }, "required": ["text", "section", "evidence", "point"], "additionalProperties": false}},
            "changes": {"type": "array", "items": {"type": "object", "properties": {
                "key": {"type": "string", "enum": keys},
                "value": {"type": "number"}
            }, "required": ["key", "value"], "additionalProperties": false}}
        },
        "required": ["observations", "changes"],
        "additionalProperties": false
    });
    json!({
        "model": req.model,
        "max_tokens": 16000,
        "system": [{"type": "text", "text": COACH_SYSTEM, "cache_control": {"type": "ephemeral"}}],
        "messages": [{"role": "user", "content": content}],
        "output_config": {"effort": "medium", "format": {"type": "json_schema", "schema": schema}},
        "fallbacks": "default"
    })
}

pub fn parse_coach(req: &Request, resp: &Value) -> Result<CoachResult, AssistError> {
    match resp["stop_reason"].as_str() {
        Some("refusal") => return Err(AssistError::Refusal),
        Some("max_tokens") => return Err(AssistError::Truncated),
        _ => {}
    }
    let text = resp["content"]
        .as_array()
        .and_then(|b| {
            b.iter()
                .find(|b| b["type"] == "text")
                .and_then(|b| b["text"].as_str())
        })
        .ok_or_else(|| AssistError::Invalid("no text in the answer".into()))?;
    #[derive(Deserialize)]
    struct A {
        observations: Vec<Observation>,
        changes: Vec<RawChange>,
    }
    let a: A = serde_json::from_str(text).map_err(|e| AssistError::Invalid(e.to_string()))?;
    let usage: Usage = serde_json::from_value(resp["usage"].clone()).unwrap_or_default();
    let model = resp["model"].as_str().unwrap_or(&req.model).to_string();
    let raw: Vec<(String, f32)> = a.changes.into_iter().map(|c| (c.key, c.value)).collect();
    let observations: Vec<Observation> = a
        .observations
        .into_iter()
        .take(3)
        .map(|mut o| {
            o.text = o.text.trim().to_string();
            o.point = Point::checked(o.point);
            o
        })
        .collect();
    let explanation = observations
        .first()
        .map(|o| o.text.clone())
        .unwrap_or_default();
    Ok(CoachResult {
        observations,
        proposal: Proposal {
            changes: check(req, &raw),
            explanation,
            cost_usd: cost(&model, &usage),
            model,
            follow_ups: vec![],
            notes: vec![],
            local: vec![],
            inverse: vec![],
            crop: None,
        },
    })
}

/// Send a request body to the Messages API (blocking). Public for the eval runner's cache.
pub fn post(key: &str, body: &Value) -> Result<Value, AssistError> {
    if key.trim().is_empty() {
        return Err(AssistError::NoKey);
    }
    let client = reqwest::blocking::Client::builder()
        .timeout(std::time::Duration::from_secs(120))
        .build()
        .map_err(|e| AssistError::Network(e.to_string()))?;
    let resp = client
        .post(API_URL)
        .header("x-api-key", key.trim())
        .header("anthropic-version", API_VERSION)
        .header("anthropic-beta", "server-side-fallback-2026-07-01")
        .header("content-type", "application/json")
        .json(body)
        .send()
        .map_err(|e| AssistError::Network(e.to_string()))?;
    let status = resp.status().as_u16();
    let v: Value = resp
        .json()
        .map_err(|e| AssistError::Invalid(e.to_string()))?;
    if status >= 400 {
        let message = v["error"]["message"].as_str().unwrap_or("").to_string();
        return Err(AssistError::Api { status, message });
    }
    Ok(v)
}

/// Ask the coach. Blocking; call it off the main thread. `req.prompt` is ignored.
pub fn coach(key: &str, req: &Request, jpeg: Option<&[u8]>) -> Result<CoachResult, AssistError> {
    let v = post(key, &coach_body(req, jpeg))?;
    let mut c = parse_coach(req, &v)?;
    if let Some(st) = jpeg.and_then(stats_from_jpeg) {
        place_clipping(&mut c.observations, &st);
    }
    Ok(c)
}

/// A clipping observation's marker goes where the clipping measurably is, not where Claude guessed.
pub fn place_clipping(observations: &mut [Observation], st: &PreviewStats) {
    for o in observations {
        match o.evidence.as_str() {
            "highlightClipping" => o.point = st.highlight_clip_point.or(o.point),
            "shadowClipping" => o.point = st.shadow_clip_point.or(o.point),
            _ => {}
        }
    }
}

// ---- natural-language auto collections -------------------------------------------------------------

/// What the library holds, so rules use real names.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Vocabulary {
    pub keywords: Vec<String>,
    pub cameras: Vec<String>,
    pub lenses: Vec<String>,
    /// (id, name) of collections, for "in collection" rules.
    pub collections: Vec<(i64, String)>,
    /// Scene labels found by photo analysis.
    pub subjects: Vec<String>,
}

/// Claude's rules for an auto collection: unchecked JSON (the catalog validates it) and a name.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RulesAnswer {
    pub name: String,
    pub rules: Value,
    pub model: String,
    pub cost_usd: f64,
}

const FIELDS: &str = "field | type | ops | notes\n\
rating | number 0-5 | is isNot lt le gt ge between | \n\
flag | text | is isNot | picked, rejected or unflagged\n\
label | text | is isNot empty notEmpty | red, yellow, green, blue, purple or none\n\
keyword | text | is isNot contains notContains startsWith endsWith empty notEmpty | is matches the keyword or any below it\n\
text | text | contains notContains | file name, camera, lens, keywords, copy name, scene labels, text in the photo\n\
fileName | text | contains notContains is isNot startsWith endsWith | \n\
fileType | text | is isNot | raw or jpeg\n\
folder | text | contains notContains is isNot startsWith endsWith | full folder path\n\
camera | text | contains notContains is isNot startsWith endsWith | make and model\n\
lens | text | contains notContains is isNot startsWith endsWith | \n\
iso | number | is lt le gt ge between empty notEmpty | \n\
focalLength | number (mm) | is lt le gt ge between empty notEmpty | \n\
aperture | number (f-number) | is lt le gt ge between empty notEmpty | \n\
shutterSpeed | number (seconds) | is lt le gt ge between empty notEmpty | \n\
captureDate | date YYYY-MM-DD | is lt gt between inLast | inLast takes a number of days\n\
edited | boolean | is | true when develop settings differ from the defaults\n\
version | boolean | is | true for an extra version of a photo (not the original)\n\
collection | number (collection id) | is isNot | \n\
faces | number | is lt le gt ge between | from photo analysis\n\
eyesClosed | boolean | is | from photo analysis\n\
softFocus | boolean | is | from photo analysis\n\
bestPick | boolean | is | best of a group of similar shots\n\
aesthetics | number -1 to 1 | lt le gt ge between | overall aesthetic score\n\
analysed | boolean | is | \n\
subject | text | contains notContains | scene labels such as dog, beach, sky\n\
photoText | text | contains notContains | text recognised in the photo";

const RULES_SYSTEM: &str = "You turn a photographer's description of a set of photos into rules for an auto \
collection in Fixtone, a photo library. Use only the fields and operators listed. Prefer the library's own \
names (keywords, cameras, lenses, collections) when the description refers to them. Dates are relative to \
today. Match \"all\" unless the description says \"or\". Give a short, natural collection name in British \
English. If the description can't be expressed with these fields, return no rules and name it \"Not possible\".";

/// Request body for an auto collection described in words (no network).
pub fn rules_body(text: &str, vocab: &Vocabulary, today: &str, model: &str) -> Value {
    let field_names = [
        "rating",
        "flag",
        "label",
        "keyword",
        "text",
        "fileName",
        "fileType",
        "folder",
        "camera",
        "lens",
        "iso",
        "focalLength",
        "aperture",
        "shutterSpeed",
        "captureDate",
        "edited",
        "version",
        "collection",
        "faces",
        "eyesClosed",
        "softFocus",
        "bestPick",
        "aesthetics",
        "analysed",
        "subject",
        "photoText",
    ];
    let ops = [
        "is",
        "isNot",
        "contains",
        "notContains",
        "startsWith",
        "endsWith",
        "lt",
        "le",
        "gt",
        "ge",
        "between",
        "inLast",
        "empty",
        "notEmpty",
    ];
    let any = json!({"anyOf": [{"type": "string"}, {"type": "number"}, {"type": "boolean"}, {"type": "null"}]});
    let schema = json!({
        "type": "object",
        "properties": {
            "name": {"type": "string"},
            "match": {"type": "string", "enum": ["all", "any", "none"]},
            "rules": {"type": "array", "items": {"type": "object", "properties": {
                "field": {"type": "string", "enum": field_names},
                "op": {"type": "string", "enum": ops},
                "value": any,
                "value2": any
            }, "required": ["field", "op", "value", "value2"], "additionalProperties": false}}
        },
        "required": ["name", "match", "rules"],
        "additionalProperties": false
    });
    let list = |v: &[String]| {
        if v.is_empty() {
            "(none)".to_string()
        } else {
            v.join(", ")
        }
    };
    let collections: Vec<String> = vocab
        .collections
        .iter()
        .map(|(id, n)| format!("{id}: {n}"))
        .collect();
    let text = format!(
        "Today is {today}.\n\nFields:\n{FIELDS}\n\nKeywords: {}\nCameras: {}\nLenses: {}\nCollections (id: name): {}\nScene labels: {}\n\nDescription: {}",
        list(&vocab.keywords), list(&vocab.cameras), list(&vocab.lenses), list(&collections),
        list(&vocab.subjects), text.trim()
    );
    json!({
        "model": model,
        "max_tokens": 8000,
        "system": [{"type": "text", "text": RULES_SYSTEM, "cache_control": {"type": "ephemeral"}}],
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
        "output_config": {"effort": "low", "format": {"type": "json_schema", "schema": schema}},
        "fallbacks": "default"
    })
}

pub fn parse_rules(model_requested: &str, resp: &Value) -> Result<RulesAnswer, AssistError> {
    match resp["stop_reason"].as_str() {
        Some("refusal") => return Err(AssistError::Refusal),
        Some("max_tokens") => return Err(AssistError::Truncated),
        _ => {}
    }
    let text = resp["content"]
        .as_array()
        .and_then(|b| {
            b.iter()
                .find(|b| b["type"] == "text")
                .and_then(|b| b["text"].as_str())
        })
        .ok_or_else(|| AssistError::Invalid("no text in the answer".into()))?;
    let mut v: Value =
        serde_json::from_str(text).map_err(|e| AssistError::Invalid(e.to_string()))?;
    let name = v["name"].as_str().unwrap_or("").trim().to_string();
    let usage: Usage = serde_json::from_value(resp["usage"].clone()).unwrap_or_default();
    let model = resp["model"]
        .as_str()
        .unwrap_or(model_requested)
        .to_string();
    // Drop nulls so optional values read as absent.
    if let Some(rules) = v["rules"].as_array_mut() {
        for r in rules {
            if let Some(o) = r.as_object_mut() {
                o.retain(|_, x| !x.is_null());
            }
        }
    }
    Ok(RulesAnswer {
        name,
        rules: json!({"match": v["match"].clone(), "rules": v["rules"].clone()}),
        cost_usd: cost(&model, &usage),
        model,
    })
}

/// Ask for auto-collection rules. Blocking.
pub fn describe_collection(
    key: &str,
    text: &str,
    vocab: &Vocabulary,
    today: &str,
    model: &str,
) -> Result<RulesAnswer, AssistError> {
    let v = post(key, &rules_body(text, vocab, today, model))?;
    parse_rules(model, &v)
}

/// Today's date (UTC) as YYYY-MM-DD.
pub fn today() -> String {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let z = secs.div_euclid(86_400) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

/// The preview Claude sees: the photo rendered with `settings` (crop included) at 1024 px on the long
/// edge, as an sRGB JPEG. About 1.5k input tokens.
pub fn preview_jpeg(frame: &pe_raw::RawFrame, settings: &Settings) -> Option<Vec<u8>> {
    let small = pe_pipeline::prepare_preview(frame, 1024);
    let img = pe_pipeline::render_display(&small, settings).ok()?;
    let enc = pe_pipeline::encode_output(&img, pe_pipeline::ColorSpace::Srgb);
    let bytes: Vec<u8> = enc
        .data
        .iter()
        .map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
        .collect();
    let rgb = image::RgbImage::from_raw(enc.width as u32, enc.height as u32, bytes)?;
    let mut out = std::io::Cursor::new(Vec::new());
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 85)
        .encode_image(&rgb)
        .ok()?;
    Some(out.into_inner())
}

/// Settings with the accepted changes applied (temperature or tint makes white balance custom).
pub fn apply(req: &Request, changes: &[Change]) -> Settings {
    let mut j = serde_json::to_value(&req.settings).unwrap_or(Value::Null);
    let mut wb: Option<(f32, f32)> = None;
    for c in changes {
        match c.key.as_str() {
            "temperature" | "tint" => {
                let (t, n) = wb.unwrap_or((
                    current(req, "temperature").unwrap_or(5500.0),
                    current(req, "tint").unwrap_or(0.0),
                ));
                wb = Some(if c.key == "temperature" {
                    (c.to, n)
                } else {
                    (t, c.to)
                });
            }
            key => {
                if let Some(slot) = j.pointer_mut(&format!("/{}", key.replace('.', "/"))) {
                    *slot = json!(c.to);
                }
            }
        }
    }
    if let Some((t, n)) = wb {
        j["whiteBalance"] = json!({"mode": "custom", "temperature": t, "tint": n});
    }
    serde_json::from_value(j).unwrap_or_else(|_| req.settings.clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(prompt: &str) -> Request {
        Request {
            prompt: prompt.into(),
            settings: Settings {
                exposure: 0.15,
                shadows: 12.0,
                ..Settings::default()
            },
            as_shot_temperature: Some(5200.0),
            as_shot_tint: Some(4.0),
            model: DEFAULT_MODEL.into(),
            history: vec![],
            selection: None,
            preview_aspect: None,
        }
    }

    fn selected(prompt: &str) -> Request {
        let mut r = req(prompt);
        r.selection = Some(Selection {
            bounds: Rect {
                left: 0.2,
                top: 0.2,
                right: 0.6,
                bottom: 0.7,
            },
            label: "Object".into(),
        });
        r
    }

    #[test]
    fn a_selection_adds_local_fields_and_rules() {
        let b = body(&selected("make this the focus"), None);
        let schema = &b["output_config"]["format"]["schema"];
        assert!(schema["required"]
            .as_array()
            .unwrap()
            .iter()
            .any(|v| v == "local"));
        assert!(
            schema["properties"]["local"]["items"]["properties"]["key"]["enum"]
                .as_array()
                .unwrap()
                .iter()
                .any(|v| v == "clarity")
        );
        let text = b["messages"][0]["content"][0]["text"].as_str().unwrap();
        assert!(text.contains("Selection: Object, inside the box left 0.20"));
        assert!(text.ends_with("Request: make this the focus"));
        let plain = body(&req("warmer"), None);
        assert!(plain["output_config"]["format"]["schema"]["properties"]
            .get("local")
            .is_none());
    }

    #[test]
    fn local_changes_and_crop_are_checked() {
        let r = selected("make this the focus");
        let answer = json!({"changes": [], "explanation": "ok", "followUps": [], "notes": [],
            "local": [{"key": "exposure", "value": 9.0}, {"key": "clarity", "value": 12}, {"key": "bogus", "value": 3}, {"key": "contrast", "value": 0}],
            "inverse": [{"key": "exposure", "value": -0.4}],
            "crop": {"use": false, "left": 0, "top": 0, "right": 1, "bottom": 1}});
        let resp = json!({"model": "claude-opus-5-5", "stop_reason": "end_turn",
            "content": [{"type": "text", "text": answer.to_string()}], "usage": {}});
        let p = parse(&r, &resp).unwrap();
        let keys: Vec<(&str, f32)> = p.local.iter().map(|c| (c.key.as_str(), c.to)).collect();
        assert_eq!(
            keys,
            [("exposure", 4.0), ("clarity", 12.0)],
            "clamped, unknown and zero dropped"
        );
        assert_eq!(p.inverse.len(), 1);
        assert_eq!(p.crop, None);
        assert!(
            parse(&req("x"), &resp).unwrap().local.is_empty(),
            "ignored without a selection"
        );
    }

    #[test]
    fn warmth_is_offered_instead_of_kelvin_and_converted_back() {
        // Eval d01: "cooled from 3745 K to 5200 K". Claude now sees Warmth, where negative is cooler.
        let mut r = req("this is way too orange");
        r.as_shot_temperature = Some(3745.0);
        let b = body(&r, None);
        let keys = &b["output_config"]["format"]["schema"]["properties"]["changes"]["items"]
            ["properties"]["key"]["enum"];
        assert!(keys.as_array().unwrap().iter().any(|k| k == "warmth"));
        assert!(
            !keys.as_array().unwrap().iter().any(|k| k == "temperature"),
            "no Kelvin offered"
        );
        let cooler = check(&r, &[("warmth".into(), -30.0)]);
        assert_eq!(cooler[0].key, "temperature");
        assert!(
            cooler[0].to < cooler[0].from,
            "negative warmth lowers the temperature: {cooler:?}"
        );
        let warmer = check(&r, &[("warmth".into(), 20.0)]);
        assert!(warmer[0].to > 3745.0);
        assert!(
            (temperature_to_warmth(&r, warmer[0].to) - 20.0).abs() <= 1.0,
            "round trip"
        );
        // Older answers in Kelvin still work.
        assert_eq!(check(&r, &[("temperature".into(), 3400.0)])[0].to, 3400.0);
    }

    #[test]
    fn named_ratios_are_exact_in_pixels() {
        // Eval s04: "crop square around the packet" on a 3:2 preview came back tall.
        let mut r = selected("crop square around the packet");
        r.preview_aspect = Some(1.5);
        r.selection = Some(Selection {
            bounds: Rect {
                left: 0.52,
                top: 0.0,
                right: 0.98,
                bottom: 1.0,
            },
            label: String::new(),
        });
        let c = check_crop(&r, 0.5, 0.0, 1.0, 1.0).unwrap();
        let px = (c.width() * 1.5) / c.height();
        assert!((px - 1.0).abs() < 1e-3, "square in pixels: {c:?} ({px})");
        assert!(c.right <= 1.0 && c.bottom <= 1.0);
        let mut wide = selected("crop to 16:9 around this");
        wide.preview_aspect = Some(1.5);
        let w = check_crop(&wide, 0.1, 0.2, 0.9, 0.65).unwrap();
        assert!(
            ((w.width() * 1.5) / w.height() - 16.0 / 9.0).abs() < 1e-3,
            "{w:?}"
        );
    }

    #[test]
    fn crops_keep_the_shape_and_centre_on_the_selection() {
        let r = selected("centre the crop on this");
        let c = check_crop(&r, 0.0, 0.1, 0.6, 0.6).unwrap();
        // The shorter side (0.5), grown to hold the 0.5-tall selection with 5% room.
        assert!(
            (c.width() - 0.525).abs() < 1e-5 && (c.height() - 0.525).abs() < 1e-5,
            "equal fractions keep the shape: {c:?}"
        );
        // Only the sides trimmed (eval s10): still a crop, not squared up to the whole frame.
        let sides = check_crop(&r, 0.2, 0.0, 0.8, 1.0).unwrap();
        assert!((sides.width() - 0.6).abs() < 1e-5, "{sides:?}");
        // Too big to centre (eval s02): shrunk until it fits centred, still holding the selection.
        let big = Request {
            selection: Some(Selection {
                bounds: Rect {
                    left: 0.43,
                    top: 0.32,
                    right: 0.83,
                    bottom: 0.95,
                },
                label: String::new(),
            }),
            ..r.clone()
        };
        let b = check_crop(&big, 0.05, 0.05, 1.0, 1.0).unwrap();
        let (bx, by) = b.centre();
        assert!(
            (bx - 0.63).abs() < 1e-4 && (by - 0.635).abs() < 1e-4,
            "centred: {b:?}"
        );
        assert!(
            b.top <= 0.32 && b.bottom >= 0.95,
            "holds the selection: {b:?}"
        );
        let (cx, cy) = c.centre();
        assert!(
            (cx - 0.4).abs() < 1e-5 && (cy - 0.45).abs() < 1e-5,
            "centred on the selection: {c:?}"
        );
        let r2 = Request {
            selection: Some(Selection {
                bounds: Rect {
                    left: 0.85,
                    top: 0.4,
                    right: 0.99,
                    bottom: 0.6,
                },
                label: String::new(),
            }),
            ..r.clone()
        };
        let c2 = check_crop(&r2, 0.0, 0.0, 0.5, 0.5).unwrap();
        assert!(
            (c2.right - 1.0).abs() < 1e-5 && (c2.width() - 0.5).abs() < 1e-5,
            "moved inside, not shrunk: {c2:?}"
        );
        let wide = Request {
            prompt: "crop to 16:9 around this".into(),
            ..r.clone()
        };
        let c3 = check_crop(&wide, 0.1, 0.2, 0.9, 0.65).unwrap();
        assert!((c3.height() - 0.45).abs() < 1e-5, "a named shape is kept");
        // Not asked to centre, the whole photo is no crop; asked to centre, it becomes a centred one.
        let around = Request {
            prompt: "more room around this".into(),
            ..r.clone()
        };
        assert_eq!(
            check_crop(&around, 0.0, 0.0, 1.0, 1.0),
            None,
            "the whole photo is no crop"
        );
        assert!(check_crop(&r, 0.0, 0.0, 1.0, 1.0).is_some());
    }

    #[test]
    fn follow_ups_are_a_conversation_with_the_image_once() {
        let mut r = req("a bit less");
        r.history = vec![
            Turn {
                prompt: "warmer".into(),
                explanation: "Warmed by 400 K.".into(),
                changes: vec![TurnChange {
                    key: "temperature".into(),
                    to: 5600.0,
                }],
            },
            Turn {
                prompt: "lift the shadows too".into(),
                explanation: "Kept the warmth, lifted the shadows.".into(),
                changes: vec![
                    TurnChange {
                        key: "temperature".into(),
                        to: 5600.0,
                    },
                    TurnChange {
                        key: "shadows".into(),
                        to: 30.0,
                    },
                ],
            },
        ];
        let b = body(&r, Some(&[0xff, 0xd8, 0xff]));
        let m = b["messages"].as_array().unwrap();
        let roles: Vec<&str> = m.iter().map(|x| x["role"].as_str().unwrap()).collect();
        assert_eq!(roles, ["user", "assistant", "user", "assistant", "user"]);
        let images = b.to_string().matches("\"type\":\"image\"").count();
        assert_eq!(images, 1, "the image is sent once");
        assert_eq!(m[0]["content"][1]["cache_control"]["type"], "ephemeral");
        assert!(m[0]["content"][1]["text"]
            .as_str()
            .unwrap()
            .ends_with("Request: warmer"));
        // History is sent as Warmth too (5600 K from 5200 K as shot is about 9 warmer).
        assert!(m[1]["content"][0]["text"]
            .as_str()
            .unwrap()
            .contains("\"key\":\"warmth\""));
        assert_eq!(m[2]["content"][0]["text"], "Request: lift the shadows too");
        assert!(m[4]["content"][0]["text"]
            .as_str()
            .unwrap()
            .starts_with("Follow-up: a bit less"));
    }

    #[test]
    fn follow_ups_are_parsed_and_capped() {
        let r = req("warmer");
        let answer = json!({"changes": [], "explanation": "ok",
            "followUps": ["Keep the floor neutral.", "", "keep the floor neutral",
                          "This one is far too long to fit on a chip in the inspector", "Deeper reds", "Softer", "Fifth"]});
        let resp = json!({"model": "claude-opus-5-5", "stop_reason": "end_turn",
            "content": [{"type": "text", "text": answer.to_string()}], "usage": {}});
        let p = parse(&r, &resp).unwrap();
        assert_eq!(
            p.follow_ups,
            ["Keep the floor neutral", "Deeper reds", "Softer"]
        );
    }

    #[test]
    fn schema_lists_every_allowed_key_and_no_geometry() {
        let r = req("x");
        let a = allowed(&r.settings);
        let s = schema(&a);
        let keys = s["properties"]["changes"]["items"]["properties"]["key"]["enum"]
            .as_array()
            .unwrap();
        assert_eq!(keys.len(), a.len());
        for k in ["exposure", "shadows", "temperature", "tint"] {
            assert!(keys.iter().any(|v| v == k), "{k} missing");
        }
        assert!(!keys
            .iter()
            .any(|v| v.as_str().unwrap().starts_with("lens.")));
        // Every allowed key really is a setting.
        for p in &a {
            assert!(current(&r, &p.key).is_some(), "{} is not a setting", p.key);
        }
    }

    #[test]
    fn body_has_image_schema_and_fallback() {
        let b = body(&req("warmer"), Some(&[0xff, 0xd8, 0xff]));
        assert_eq!(b["model"], DEFAULT_MODEL);
        assert_eq!(b["messages"][0]["content"][0]["type"], "image");
        assert_eq!(b["output_config"]["format"]["type"], "json_schema");
        assert_eq!(b["fallbacks"], "default");
        let text = b["messages"][0]["content"][1]["text"].as_str().unwrap();
        assert!(text.ends_with("Request: warmer"));
        assert!(text.contains(
            "warmth | Warmth (+ warmer, − cooler; 0 = as now) | White Balance | -100 | 100 | 0 | 0"
        ));
    }

    #[test]
    fn checks_clamps_and_drops() {
        let r = req("x");
        let got = check(
            &r,
            &[
                ("exposure".into(), 9.0),        // clamped to +5
                ("shadows".into(), 12.0),        // no-op, dropped
                ("lens.distortion".into(), 5.0), // not allowed
                ("bogus".into(), 1.0),
                ("contrast".into(), 10.0),
                ("contrast".into(), 20.0), // last wins
                ("temperature".into(), 5650.0),
            ],
        );
        let keys: Vec<&str> = got.iter().map(|c| c.key.as_str()).collect();
        assert_eq!(keys, ["temperature", "exposure", "contrast"]);
        assert_eq!(got[1].to, 5.0);
        assert_eq!(got[2].to, 20.0);
        assert_eq!(got[0].from, 5200.0, "temperature starts from as shot");
    }

    #[test]
    fn parses_a_recorded_answer() {
        let resp: Value =
            serde_json::from_str(include_str!("../tests/fixtures/warmer.json")).unwrap();
        let r = req("warmer, lift the shadows");
        let p = parse(&r, &resp).unwrap();
        assert_eq!(p.changes.len(), 3);
        assert!(p.explanation.starts_with("Warmed"));
        assert!(p.cost_usd > 0.0 && p.cost_usd < 0.1);
        let s = apply(&r, &p.changes);
        assert_eq!(s.shadows, 38.0);
        assert_eq!(
            s.white_balance,
            WhiteBalance::Custom {
                temperature: 5650.0,
                tint: 7.0
            }
        );
        assert_eq!(s.exposure, 0.15, "untouched sliders keep their values");
    }

    #[test]
    fn refusal_and_truncation_are_errors() {
        let r = req("x");
        assert!(matches!(
            parse(&r, &json!({"stop_reason": "refusal", "content": []})),
            Err(AssistError::Refusal)
        ));
        assert!(matches!(
            parse(&r, &json!({"stop_reason": "max_tokens", "content": []})),
            Err(AssistError::Truncated)
        ));
        assert_eq!(
            AssistError::Api {
                status: 529,
                message: String::new()
            }
            .kind(),
            "overloaded"
        );
    }

    #[test]
    fn coach_parses_and_measures() {
        let r = req("");
        let resp = json!({
            "model": "claude-opus-5-5", "stop_reason": "end_turn",
            "usage": {"input_tokens": 6000, "output_tokens": 600},
            "content": [{"type": "text", "text": serde_json::to_string(&json!({
                "observations": [
                    {"text": " Highlights clip on 2.1% of the photo, mostly the wet floor. ", "section": "Tone", "evidence": "highlightClipping"},
                    {"text": "a", "section": "Tone", "evidence": "none"},
                    {"text": "b", "section": "Tone", "evidence": "none"},
                    {"text": "c", "section": "Tone", "evidence": "none"}],
                "changes": [{"key": "highlights", "value": -48}, {"key": "whites", "value": -8}]
            })).unwrap()}]
        });
        let c = parse_coach(&r, &resp).unwrap();
        assert_eq!(c.observations.len(), 3, "at most three");
        assert!(c.observations[0].text.starts_with("Highlights"));
        assert_eq!(c.proposal.changes.len(), 2);
        let b = coach_body(&r, None);
        assert_eq!(
            b["output_config"]["format"]["schema"]["required"],
            json!(["observations", "changes"])
        );
        assert_eq!(c.observations[1].point, None, "no point given");
        // A white JPEG is 100% highlight-clipped.
        let white = image::RgbImage::from_pixel(8, 8, image::Rgb([255, 255, 255]));
        let mut j = std::io::Cursor::new(Vec::new());
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut j, 95)
            .encode_image(&white)
            .unwrap();
        let st = stats_from_jpeg(&j.into_inner()).unwrap();
        assert!(st.highlight_clip_pct > 99.0);
    }

    #[test]
    fn notes_keep_only_points_on_the_photo() {
        let r = req("warmer");
        let answer = json!({"changes": [], "explanation": "ok", "followUps": [], "notes": [
            {"text": " The floor darkens. ", "point": {"x": 0.8, "y": 0.75}},
            {"text": "Everywhere", "point": {"x": -1, "y": -1}},
            {"text": "", "point": {"x": 0.2, "y": 0.2}},
            {"text": "b", "point": {"x": 0.1, "y": 0.1}}, {"text": "c", "point": {"x": 0.1, "y": 0.2}},
            {"text": "d", "point": {"x": 0.3, "y": 0.3}}]});
        let resp = json!({"model": "claude-opus-5-5", "stop_reason": "end_turn",
            "content": [{"type": "text", "text": answer.to_string()}], "usage": {}});
        let p = parse(&r, &resp).unwrap();
        assert_eq!(p.notes.len(), 3);
        assert_eq!(p.notes[0].text, "The floor darkens.");
        assert_eq!(p.notes[0].point, Some(Point { x: 0.8, y: 0.75 }));
    }

    #[test]
    fn clipping_markers_go_where_the_clipping_is() {
        // Black photo with a white patch in the bottom-right corner.
        let mut img = image::RgbImage::from_pixel(64, 64, image::Rgb([40, 40, 40]));
        for y in 48..60 {
            for x in 50..62 {
                img.put_pixel(x, y, image::Rgb([255, 255, 255]));
            }
        }
        let mut j = std::io::Cursor::new(Vec::new());
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut j, 100)
            .encode_image(&img)
            .unwrap();
        let st = stats_from_jpeg(&j.into_inner()).unwrap();
        let p = st.highlight_clip_point.unwrap();
        assert!(p.x > 0.75 && p.y > 0.7, "{p:?}");
        let mut obs = vec![Observation {
            text: "clips".into(),
            section: "Tone".into(),
            evidence: "highlightClipping".into(),
            point: Some(Point { x: 0.1, y: 0.1 }),
        }];
        place_clipping(&mut obs, &st);
        assert_eq!(obs[0].point, st.highlight_clip_point);
    }

    #[test]
    fn rules_answer_is_unwrapped() {
        let resp = json!({"model": "claude-opus-5-5", "stop_reason": "end_turn",
            "usage": {"input_tokens": 2000, "output_tokens": 200},
            "content": [{"type": "text", "text": r#"{"name":"Tuesday's closed eyes","match":"all","rules":[{"field":"eyesClosed","op":"is","value":true,"value2":null},{"field":"captureDate","op":"is","value":"2026-11-24","value2":null}]}"#}]});
        let a = parse_rules(DEFAULT_MODEL, &resp).unwrap();
        assert_eq!(a.name, "Tuesday's closed eyes");
        assert_eq!(a.rules["rules"][0]["field"], "eyesClosed");
        assert!(a.rules["rules"][0].get("value2").is_none(), "nulls dropped");
        let b = rules_body("x", &Vocabulary::default(), "2026-11-30", DEFAULT_MODEL);
        assert!(b["messages"][0]["content"][0]["text"]
            .as_str()
            .unwrap()
            .starts_with("Today is 2026-11-30."));
        assert_eq!(today().len(), 10);
    }

    #[test]
    fn no_key_fails_fast() {
        assert!(matches!(
            describe_edit(" ", &req("x"), None),
            Err(AssistError::NoKey)
        ));
    }
}
