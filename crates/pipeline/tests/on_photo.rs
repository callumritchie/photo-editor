//! On-photo tools: point sampling and the white-balance eyedropper, on real raws.
use std::path::PathBuf;

use pe_pipeline::{neutral_white_balance, sample_point, Settings};

const CAMERAS: [&str; 4] = [
    "Nikon-D750.nef",
    "Canon-EOS_5D_Mark_III.cr2",
    "Fujifilm-X-T3.raf",
    "Sony-ILCE-7M3.arw",
];

fn preview(name: &str) -> Option<pe_raw::RawFrame> {
    let raw = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/raw")
        .join(name);
    raw.exists()
        .then(|| pe_pipeline::prepare_preview(&pe_raw::decode_file(&raw).unwrap(), 512))
}

fn settings(v: serde_json::Value) -> Settings {
    serde_json::from_value(v).unwrap()
}

fn grid() -> impl Iterator<Item = (f32, f32)> {
    (1..10).flat_map(|i| (1..10).map(move |j| (i as f32 / 10.0, j as f32 / 10.0)))
}

#[test]
fn picked_white_balance_renders_that_point_neutral() {
    for cam in CAMERAS {
        let Some(frame) = preview(cam) else { continue };
        let mut checked = 0;
        for (fx, fy) in grid() {
            let Some((t, tint)) = neutral_white_balance(&frame, &Settings::default(), fx, fy)
            else {
                continue;
            };
            // Strongly coloured points land outside the slider range and get clamped; a clamped
            // answer cannot neutralise them, so only in-range answers are checked.
            use pe_colour::cct::{T_MAX, T_MIN};
            if !(T_MIN * 1.05..T_MAX * 0.95).contains(&t) || tint.abs() > 140.0 {
                continue;
            }
            let s = settings(serde_json::json!({
                "whiteBalance": {"mode": "custom", "temperature": t, "tint": tint}
            }));
            let p = sample_point(&frame, &s, fx, fy).unwrap();
            assert!(
                p.oklch[1] < 0.01,
                "{cam} at ({fx}, {fy}): {t} K / {tint} leaves chroma {}",
                p.oklch[1]
            );
            checked += 1;
        }
        assert!(checked >= 5, "{cam}: only {checked} usable points");
    }
}

#[test]
fn clipped_or_black_points_give_no_white_balance() {
    let Some(mut frame) = preview(CAMERAS[0]) else {
        return;
    };
    frame.data.iter_mut().for_each(|v| *v = 1.0);
    assert_eq!(
        neutral_white_balance(&frame, &Settings::default(), 0.5, 0.5),
        None
    );
    frame.data.iter_mut().for_each(|v| *v = 0.0);
    assert_eq!(
        neutral_white_balance(&frame, &Settings::default(), 0.5, 0.5),
        None
    );
}

#[test]
fn mixer_hue_bands_come_from_before_the_mixer() {
    let Some(frame) = preview(CAMERAS[0]) else {
        return;
    };
    let base = sample_point(&frame, &Settings::default(), 0.4, 0.6).unwrap();
    let mixed = settings(serde_json::json!({
        "hsl": {"hue": [100, 100, 100, 100, 100, 100, 100, 100],
                "saturation": [-100, -100, -100, -100, -100, -100, -100, -100]}
    }));
    let after = sample_point(&frame, &mixed, 0.4, 0.6).unwrap();
    assert_eq!(
        base.oklab, after.oklab,
        "a targeted drag must not move its own target"
    );
    assert_eq!(base.bands, after.bands);
    assert_ne!(
        base.display_srgb, after.display_srgb,
        "the finished pixel does change"
    );
    let (a, b, t) = base.bands;
    assert_eq!(b, (a + 1) % pe_pipeline::HUE_BANDS);
    assert!((0.0..=1.0).contains(&t));
}

#[test]
fn curve_input_is_independent_of_the_curve() {
    let Some(frame) = preview(CAMERAS[1]) else {
        return;
    };
    let flat = settings(serde_json::json!({"toneCurve": [[0, 128], [255, 128]]}));
    let a = sample_point(&frame, &Settings::default(), 0.5, 0.5).unwrap();
    let b = sample_point(&frame, &flat, 0.5, 0.5).unwrap();
    assert!((a.curve_input - b.curve_input).abs() < 1e-3);
    assert!((0.0..=255.0).contains(&a.curve_input));
    for v in b.display_srgb {
        assert!(
            (v - 128.0 / 255.0).abs() < 0.01,
            "flat curve gives mid grey, got {v}"
        );
    }
}

#[test]
fn pick_color_is_the_sample_oklab() {
    let Some(frame) = preview(CAMERAS[2]) else {
        return;
    };
    let s = Settings::default();
    assert_eq!(
        pe_pipeline::pick_color(&frame, &s, 0.3, 0.3).unwrap(),
        sample_point(&frame, &s, 0.3, 0.3).unwrap().oklab
    );
}
