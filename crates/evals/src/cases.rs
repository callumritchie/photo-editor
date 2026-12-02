//! Eval cases (`evals/cases/*.jsonl`): one JSON object per line.

use serde::Deserialize;
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Suite {
    Describe,
    Selection,
    Coach,
    Collections,
}

impl Suite {
    pub const ALL: [Suite; 4] = [
        Suite::Describe,
        Suite::Selection,
        Suite::Coach,
        Suite::Collections,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Suite::Describe => "describe",
            Suite::Selection => "selection",
            Suite::Coach => "coach",
            Suite::Collections => "collections",
        }
    }

    pub fn parse(s: &str) -> Option<Vec<Suite>> {
        if s == "all" {
            return Some(Self::ALL.to_vec());
        }
        Self::ALL.iter().find(|x| x.name() == s).map(|x| vec![*x])
    }
}

/// What a slider answer should look like. Deltas are `to - from` per key (local masks start at 0).
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Expect {
    /// "+" or "-": the key must change in that direction.
    #[serde(default)]
    pub dir: BTreeMap<String, String>,
    /// At least one of these goes up / down.
    #[serde(default)]
    pub any_up: Vec<String>,
    #[serde(default)]
    pub any_down: Vec<String>,
    /// None of these goes up.
    #[serde(default)]
    pub not_up: Vec<String>,
    /// These are left alone.
    #[serde(default)]
    pub untouched: Vec<String>,
    /// |delta| at most / at least this, when the key changes (min: must change).
    #[serde(default)]
    pub max_delta: BTreeMap<String, f64>,
    #[serde(default)]
    pub min_delta: BTreeMap<String, f64>,
    pub max_changes: Option<usize>,
    /// Nothing should change (deltas within `noChangeTolerance` for listed keys are allowed).
    #[serde(default)]
    pub no_change: bool,
    #[serde(default)]
    pub no_change_tolerance: BTreeMap<String, f64>,
    /// Not possible with sliders: no changes and a reason.
    #[serde(default)]
    pub refuse: bool,
    /// Passes if any of these passes.
    #[serde(default)]
    pub any_of: Vec<Expect>,
    /// Follow-up: every key in both turns moves less (same sign) than in the first.
    #[serde(default)]
    pub shrinks: bool,
    // Selection
    pub local: Option<Box<Expect>>,
    pub inverse: Option<Box<Expect>>,
    /// No global slider changes.
    #[serde(default)]
    pub global_untouched: bool,
    pub crop: Option<CropExpect>,
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CropExpect {
    /// Share of the selection box that must be inside the crop.
    pub contains: Option<f64>,
    /// Max distance between crop and selection centres (each axis, fractions of the frame).
    pub centred: Option<f64>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SelectionSpec {
    /// left, top, right, bottom in fractions of the photo.
    #[serde(rename = "box")]
    pub bounds: [f32; 4],
    pub label: String,
}

/// A describe, selection or coach case.
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PhotoCase {
    pub id: String,
    /// File name in `fixtures/raw`.
    pub photo: String,
    #[serde(default)]
    pub tuple: String,
    /// Prompts in order; the second and later are follow-ups. Empty for the coach.
    #[serde(default)]
    pub turns: Vec<String>,
    pub selection: Option<SelectionSpec>,
    /// The photo shows people (follow-ups may then mention skin, faces or people).
    #[serde(default)]
    pub people: bool,
    #[serde(default)]
    pub expect: Expect,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RuleExpect {
    /// One field name or several accepted ones.
    pub field: OneOrMany<String>,
    pub ops: Vec<String>,
    /// String: contained (case-insensitive); number(s): one of; bool: equal. None: any value.
    pub value: Option<serde_json::Value>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(untagged)]
pub enum OneOrMany<T> {
    One(T),
    Many(Vec<T>),
}

impl<T: PartialEq> OneOrMany<T> {
    pub fn contains(&self, x: &T) -> bool {
        match self {
            OneOrMany::One(v) => v == x,
            OneOrMany::Many(v) => v.contains(x),
        }
    }
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CollectionExpect {
    #[serde(default)]
    pub rules: Vec<RuleExpect>,
    #[serde(default)]
    pub not_possible: bool,
    pub max_rules: Option<usize>,
    /// Accepted match modes (default: all).
    pub r#match: Option<Vec<String>>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct CollectionCase {
    pub id: String,
    pub text: String,
    #[serde(default)]
    pub expect: CollectionExpect,
}

fn read_jsonl<T: for<'de> Deserialize<'de>>(path: &Path) -> anyhow::Result<Vec<T>> {
    let text = std::fs::read_to_string(path)?;
    text.lines()
        .enumerate()
        .filter(|(_, l)| !l.trim().is_empty())
        .map(|(i, l)| {
            serde_json::from_str(l)
                .map_err(|e| anyhow::anyhow!("{}:{}: {e}", path.display(), i + 1))
        })
        .collect()
}

pub fn photo_cases(dir: &Path, suite: Suite) -> anyhow::Result<Vec<PhotoCase>> {
    read_jsonl(&dir.join(format!("{}.jsonl", suite.name())))
}

pub fn collection_cases(dir: &Path) -> anyhow::Result<Vec<CollectionCase>> {
    read_jsonl(&dir.join("collections.jsonl"))
}
