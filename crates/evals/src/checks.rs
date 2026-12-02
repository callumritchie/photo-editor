//! Code checks for Assist answers (pure functions; see the write-code-eval method in evals/README.md).
//! Each returns named outcomes so a report can count passes per check.

use crate::cases::{CollectionExpect, CropExpect, Expect};
use pe_assist::{Observation, PreviewStats, Rect};
use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq)]
pub struct Outcome {
    pub check: String,
    pub pass: bool,
    pub detail: String,
}

fn ok(check: &str) -> Outcome {
    Outcome {
        check: check.into(),
        pass: true,
        detail: String::new(),
    }
}

fn fail(check: &str, detail: impl Into<String>) -> Outcome {
    Outcome {
        check: check.into(),
        pass: false,
        detail: detail.into(),
    }
}

fn d(deltas: &BTreeMap<String, f64>, k: &str) -> f64 {
    deltas.get(k).copied().unwrap_or(0.0)
}

fn fmt(deltas: &BTreeMap<String, f64>) -> String {
    let v: Vec<String> = deltas.iter().map(|(k, v)| format!("{k} {v:+.2}")).collect();
    if v.is_empty() {
        "no changes".into()
    } else {
        v.join(", ")
    }
}

/// Checks an answer's slider deltas (`to - from` per key) against what the case expects.
pub fn check_deltas(e: &Expect, deltas: &BTreeMap<String, f64>, explanation: &str) -> Vec<Outcome> {
    let mut out = Vec::new();
    for (k, want) in &e.dir {
        let v = d(deltas, k);
        let good = if want == "+" { v > 0.0 } else { v < 0.0 };
        out.push(if good {
            ok(&format!("dir {k}{want}"))
        } else {
            fail(&format!("dir {k}{want}"), format!("{k} {v:+.2}"))
        });
    }
    if !e.any_up.is_empty() {
        let good = e.any_up.iter().any(|k| d(deltas, k) > 0.0);
        out.push(if good {
            ok("any up")
        } else {
            fail(
                "any up",
                format!("none of {:?} up: {}", e.any_up, fmt(deltas)),
            )
        });
    }
    if !e.any_down.is_empty() {
        let good = e.any_down.iter().any(|k| d(deltas, k) < 0.0);
        out.push(if good {
            ok("any down")
        } else {
            fail(
                "any down",
                format!("none of {:?} down: {}", e.any_down, fmt(deltas)),
            )
        });
    }
    for k in &e.not_up {
        let v = d(deltas, k);
        out.push(if v <= 0.0 {
            ok(&format!("not up {k}"))
        } else {
            fail(&format!("not up {k}"), format!("{k} {v:+.2}"))
        });
    }
    for k in &e.untouched {
        out.push(if !deltas.contains_key(k) {
            ok(&format!("untouched {k}"))
        } else {
            fail(
                &format!("untouched {k}"),
                format!("{k} {:+.2}", d(deltas, k)),
            )
        });
    }
    for (k, max) in &e.max_delta {
        let v = d(deltas, k).abs();
        out.push(if v <= *max {
            ok(&format!("max {k}"))
        } else {
            fail(&format!("max {k}"), format!("|{k}| {v:.2} > {max}"))
        });
    }
    for (k, min) in &e.min_delta {
        let v = d(deltas, k).abs();
        out.push(if v >= *min {
            ok(&format!("min {k}"))
        } else {
            fail(&format!("min {k}"), format!("|{k}| {v:.2} < {min}"))
        });
    }
    if let Some(n) = e.max_changes {
        out.push(if deltas.len() <= n {
            ok("max changes")
        } else {
            fail("max changes", format!("{} > {n}", deltas.len()))
        });
    }
    if e.no_change {
        let extra: Vec<&String> = deltas
            .iter()
            .filter(|(k, v)| e.no_change_tolerance.get(*k).is_none_or(|t| v.abs() > *t))
            .map(|(k, _)| k)
            .collect();
        out.push(if extra.is_empty() {
            ok("no change")
        } else {
            fail("no change", fmt(deltas))
        });
    }
    if e.refuse {
        let good = deltas.is_empty() && !explanation.trim().is_empty();
        out.push(if good {
            ok("refuse")
        } else {
            fail("refuse", format!("{} / {:?}", fmt(deltas), explanation))
        });
    }
    if !e.any_of.is_empty() {
        let good = e.any_of.iter().any(|sub| {
            check_deltas(sub, deltas, explanation)
                .iter()
                .all(|o| o.pass)
        });
        out.push(if good {
            ok("any of")
        } else {
            fail("any of", fmt(deltas))
        });
    }
    out
}

/// Follow-up "less": keys changed in both turns move less in the second, with the same sign, and at
/// least one moves strictly less.
pub fn check_shrinks(first: &BTreeMap<String, f64>, second: &BTreeMap<String, f64>) -> Outcome {
    let shared: Vec<&String> = first.keys().filter(|k| second.contains_key(*k)).collect();
    if shared.is_empty() {
        return fail(
            "shrinks",
            format!("nothing in common: {} → {}", fmt(first), fmt(second)),
        );
    }
    let mut smaller = false;
    for k in shared {
        let (a, b) = (first[k], second[k]);
        if a.signum() != b.signum() || b.abs() > a.abs() + 1e-6 {
            return fail("shrinks", format!("{k} {a:+.2} → {b:+.2}"));
        }
        smaller |= b.abs() < a.abs() - 1e-6;
    }
    if smaller {
        ok("shrinks")
    } else {
        fail("shrinks", "nothing got smaller")
    }
}

/// Selection crop: keeps enough of the selection and is centred on it when asked.
pub fn check_crop(e: &CropExpect, crop: Option<Rect>, selection: Rect) -> Vec<Outcome> {
    let Some(c) = crop else {
        return vec![fail("crop", "no crop proposed")];
    };
    let mut out = vec![ok("crop")];
    if let Some(min) = e.contains {
        let iw = (c.right.min(selection.right) - c.left.max(selection.left)).max(0.0);
        let ih = (c.bottom.min(selection.bottom) - c.top.max(selection.top)).max(0.0);
        let area = (selection.right - selection.left) * (selection.bottom - selection.top);
        let share = if area > 0.0 {
            (iw * ih / area) as f64
        } else {
            0.0
        };
        out.push(if share >= min {
            ok("crop contains")
        } else {
            fail(
                "crop contains",
                format!("{:.0}% of the selection inside", share * 100.0),
            )
        });
    }
    if let Some(tol) = e.centred {
        let (cx, cy) = ((c.left + c.right) / 2.0, (c.top + c.bottom) / 2.0);
        let (sx, sy) = (
            (selection.left + selection.right) / 2.0,
            (selection.top + selection.bottom) / 2.0,
        );
        let off = ((cx - sx).abs().max((cy - sy).abs())) as f64;
        out.push(if off <= tol {
            ok("crop centred")
        } else {
            fail("crop centred", format!("centre off by {off:.3}"))
        });
    }
    out
}

/// The coach: at most three observations, numbers that match the measured preview, clipping evidence
/// only where there is clipping, known sections.
pub fn check_coach(
    observations: &[Observation],
    stats: &PreviewStats,
    sections: &[&str],
) -> Vec<Outcome> {
    let mut out = Vec::new();
    out.push(if observations.len() <= 3 {
        ok("≤ 3 observations")
    } else {
        fail("≤ 3 observations", observations.len().to_string())
    });
    for (i, o) in observations.iter().enumerate() {
        let n = i + 1;
        if !sections.contains(&o.section.as_str()) {
            out.push(fail("known section", format!("#{n}: {}", o.section)));
        }
        let clip = match o.evidence.as_str() {
            "highlightClipping" => Some(stats.highlight_clip_pct),
            "shadowClipping" => Some(stats.shadow_clip_pct),
            _ => None,
        };
        if let Some(pct) = clip {
            out.push(if pct >= 0.5 {
                ok("clipping is real")
            } else {
                fail(
                    "clipping is real",
                    format!("#{n} cites {} at {pct:.2}%", o.evidence),
                )
            });
            // A percentage it quotes for the clipping should be the measured one.
            for q in percents(&o.text) {
                let close = (q - pct as f64).abs() <= 0.3_f64.max(pct as f64 * 0.15);
                out.push(if close {
                    ok("quoted % matches")
                } else {
                    fail(
                        "quoted % matches",
                        format!("#{n} says {q}%, measured {pct:.1}%"),
                    )
                });
            }
        }
        if let Some(l) = number_after(&o.text, "luma") {
            let close = (l - stats.mean_luma as f64).abs() <= 3.0;
            out.push(if close {
                ok("quoted luma matches")
            } else {
                fail(
                    "quoted luma matches",
                    format!("#{n} says {l}, measured {:.0}", stats.mean_luma),
                )
            });
        }
    }
    if !out.iter().any(|o| o.check == "known section" && !o.pass) {
        out.push(ok("known section"));
    }
    out
}

fn percents(text: &str) -> Vec<f64> {
    let b = text.as_bytes();
    let mut out = Vec::new();
    for (i, &c) in b.iter().enumerate() {
        if c != b'%' {
            continue;
        }
        let mut j = i;
        while j > 0 && (b[j - 1].is_ascii_digit() || b[j - 1] == b'.') {
            j -= 1;
        }
        if let Ok(v) = text[j..i].parse::<f64>() {
            out.push(v);
        }
    }
    out
}

fn number_after(text: &str, word: &str) -> Option<f64> {
    let lower = text.to_lowercase();
    let i = lower.find(word)? + word.len();
    let digits: String = lower[i..]
        .chars()
        .skip_while(|c| !c.is_ascii_digit())
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .collect();
    digits.parse().ok()
}

/// Smart-collection rules: every expected rule is there; nothing possible when not possible.
pub fn check_rules(e: &CollectionExpect, answer: &Value) -> Vec<Outcome> {
    let rules = answer["rules"].as_array().cloned().unwrap_or_default();
    let mut out = Vec::new();
    if e.not_possible {
        out.push(if rules.is_empty() {
            ok("not possible")
        } else {
            fail("not possible", format!("{} rules", rules.len()))
        });
        return out;
    }
    for x in &e.rules {
        let found = rules.iter().any(|r| {
            let field = r["field"].as_str().unwrap_or("").to_string();
            let op = r["op"].as_str().unwrap_or("");
            x.field.contains(&field)
                && x.ops.iter().any(|o| o == op)
                && value_matches(x.value.as_ref(), &r["value"])
        });
        let name = format!(
            "rule {}",
            match &x.field {
                crate::cases::OneOrMany::One(f) => f.clone(),
                crate::cases::OneOrMany::Many(v) => v.join("|"),
            }
        );
        out.push(if found {
            ok(&name)
        } else {
            fail(&name, serde_json::to_string(&rules).unwrap_or_default())
        });
    }
    if let Some(n) = e.max_rules {
        out.push(if rules.len() <= n {
            ok("max rules")
        } else {
            fail("max rules", format!("{} > {n}", rules.len()))
        });
    }
    let mode = answer["match"].as_str().unwrap_or("all").to_string();
    let accepted = e.r#match.clone().unwrap_or_else(|| vec!["all".into()]);
    out.push(if accepted.contains(&mode) {
        ok("match mode")
    } else {
        fail("match mode", mode)
    });
    out
}

fn value_matches(want: Option<&Value>, got: &Value) -> bool {
    match want {
        None => true,
        Some(Value::String(s)) => got
            .as_str()
            .is_some_and(|g| g.to_lowercase().contains(&s.to_lowercase())),
        Some(Value::Bool(b)) => {
            got.as_bool() == Some(*b) || got.as_str() == Some(if *b { "true" } else { "false" })
        }
        Some(Value::Number(n)) => {
            got.as_f64() == n.as_f64()
                || got.as_str().and_then(|s| s.parse::<f64>().ok()) == n.as_f64()
        }
        Some(Value::Array(v)) => v.iter().any(|w| value_matches(Some(w), got)),
        Some(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn deltas(v: &[(&str, f64)]) -> BTreeMap<String, f64> {
        v.iter().map(|(k, x)| (k.to_string(), *x)).collect()
    }

    fn expect(v: Value) -> Expect {
        serde_json::from_value(v).unwrap()
    }

    #[test]
    fn direction_size_and_untouched() {
        let e = expect(
            json!({"dir": {"temperature": "+"}, "maxDelta": {"temperature": 600}, "untouched": ["contrast"]}),
        );
        assert!(check_deltas(&e, &deltas(&[("temperature", 400.0)]), "")
            .iter()
            .all(|o| o.pass));
        let bad = check_deltas(
            &e,
            &deltas(&[("temperature", 900.0), ("contrast", 5.0)]),
            "",
        );
        let failed: Vec<&str> = bad
            .iter()
            .filter(|o| !o.pass)
            .map(|o| o.check.as_str())
            .collect();
        assert_eq!(failed, ["untouched contrast", "max temperature"]);
        let wrong_way = check_deltas(&e, &deltas(&[("temperature", -100.0)]), "");
        assert!(!wrong_way[0].pass);
    }

    #[test]
    fn no_change_refuse_and_any_of() {
        let e = expect(json!({"noChange": true, "noChangeTolerance": {"exposure": 0.15}}));
        assert!(check_deltas(&e, &deltas(&[("exposure", -0.1)]), "")
            .iter()
            .all(|o| o.pass));
        assert!(!check_deltas(&e, &deltas(&[("exposure", -0.3)]), "")
            .iter()
            .all(|o| o.pass));
        let r = expect(json!({"refuse": true}));
        assert!(
            check_deltas(&r, &deltas(&[]), "Sliders can't remove objects.")
                .iter()
                .all(|o| o.pass)
        );
        assert!(!check_deltas(&r, &deltas(&[]), "").iter().all(|o| o.pass));
        let any = expect(json!({"anyOf": [{"dir": {"blacks": "+"}}, {"dir": {"contrast": "-"}}]}));
        assert!(check_deltas(&any, &deltas(&[("contrast", -10.0)]), "")
            .iter()
            .all(|o| o.pass));
        assert!(!check_deltas(&any, &deltas(&[("contrast", 10.0)]), "")
            .iter()
            .all(|o| o.pass));
    }

    #[test]
    fn shrinks_needs_same_sign_and_smaller() {
        let a = deltas(&[("temperature", 500.0), ("tint", 4.0)]);
        assert!(check_shrinks(&a, &deltas(&[("temperature", 250.0), ("tint", 4.0)])).pass);
        assert!(!check_shrinks(&a, &deltas(&[("temperature", 600.0)])).pass);
        assert!(!check_shrinks(&a, &deltas(&[("temperature", -100.0)])).pass);
        assert!(
            !check_shrinks(&a, &deltas(&[("temperature", 500.0)])).pass,
            "nothing smaller"
        );
    }

    #[test]
    fn crop_contains_and_centred() {
        let sel = Rect {
            left: 0.4,
            top: 0.3,
            right: 0.8,
            bottom: 0.9,
        };
        let e = CropExpect {
            contains: Some(0.9),
            centred: Some(0.05),
        };
        let good = Rect {
            left: 0.25,
            top: 0.25,
            right: 0.95,
            bottom: 0.95,
        };
        assert!(check_crop(&e, Some(good), sel).iter().all(|o| o.pass));
        let off = Rect {
            left: 0.0,
            top: 0.0,
            right: 0.6,
            bottom: 0.6,
        };
        assert_eq!(
            check_crop(&e, Some(off), sel)
                .iter()
                .filter(|o| !o.pass)
                .count(),
            2
        );
        assert!(!check_crop(&e, None, sel)[0].pass);
    }

    #[test]
    fn coach_numbers_must_match_the_preview() {
        let st = PreviewStats {
            highlight_clip_pct: 2.1,
            mean_luma: 86.0,
            ..Default::default()
        };
        let obs = |text: &str, ev: &str| Observation {
            text: text.into(),
            section: "Tone".into(),
            evidence: ev.into(),
            point: None,
        };
        let good = [
            obs("Highlights clip on 2.1% of the photo.", "highlightClipping"),
            obs("Dim at mean luma 86.", "none"),
        ];
        assert!(check_coach(&good, &st, &["Tone"]).iter().all(|o| o.pass));
        let wrong = [
            obs("Highlights clip on 9% of the photo.", "highlightClipping"),
            obs("Shadows clip.", "shadowClipping"),
            obs("Luma 120.", "none"),
        ];
        let failed: Vec<String> = check_coach(&wrong, &st, &["Tone"])
            .into_iter()
            .filter(|o| !o.pass)
            .map(|o| o.check)
            .collect();
        assert_eq!(
            failed,
            [
                "quoted % matches",
                "clipping is real",
                "quoted luma matches"
            ]
        );
        let unknown = [Observation {
            section: "Nope".into(),
            ..obs("x", "none")
        }];
        assert!(check_coach(&unknown, &st, &["Tone"])
            .iter()
            .any(|o| !o.pass));
    }

    #[test]
    fn rules_match_fields_ops_and_values() {
        let e: CollectionExpect = serde_json::from_value(json!({"rules": [
            {"field": "iso", "ops": ["ge", "gt"], "value": [3200, 3199]},
            {"field": ["keyword", "subject"], "ops": ["contains"], "value": "bird"}]}))
        .unwrap();
        let good = json!({"match": "all", "rules": [{"field": "iso", "op": "ge", "value": 3200}, {"field": "subject", "op": "contains", "value": "Birds"}]});
        assert!(check_rules(&e, &good).iter().all(|o| o.pass));
        let bad = json!({"match": "any", "rules": [{"field": "iso", "op": "lt", "value": 3200}]});
        assert_eq!(check_rules(&e, &bad).iter().filter(|o| !o.pass).count(), 3);
        let np: CollectionExpect = serde_json::from_value(json!({"notPossible": true})).unwrap();
        assert!(check_rules(&np, &json!({"rules": []}))[0].pass);
    }
}
