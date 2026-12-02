//! Auto perspective on real raws: the suggestion is an absolute angle, so it should land in the same place
//! whatever straightening the photo starts with.
use std::path::PathBuf;

use pe_pipeline::perspective::{suggest_perspective, PerspectiveMode};
use pe_pipeline::Settings;

fn preview(name: &str) -> Option<pe_raw::RawFrame> {
    let raw = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/raw")
        .join(name);
    raw.exists()
        .then(|| pe_pipeline::prepare_preview(&pe_raw::decode_file(&raw).unwrap(), 512))
}

#[test]
fn level_is_independent_of_the_starting_angle() {
    let mut checked = 0;
    for cam in [
        "Canon-EOS_5D_Mark_III.cr2",
        "Fujifilm-X-Pro2-uncompressed.raf",
        "Panasonic-DC-G9.rw2",
    ] {
        let Some(frame) = preview(cam) else { continue };
        let Some(a) =
            suggest_perspective(&frame, &Settings::default(), PerspectiveMode::Level).unwrap()
        else {
            continue;
        };
        let mut s = Settings::default();
        s.crop.angle = 3.0;
        let b = suggest_perspective(&frame, &s, PerspectiveMode::Level)
            .unwrap()
            .expect("lines still found");
        println!(
            "{cam}: {:.2}° from 0, {:.2}° from 3 (residual {:.2})",
            a.angle, b.angle, b.residual
        );
        assert!(
            (a.angle - b.angle).abs() < 0.6,
            "{cam}: {} vs {}",
            a.angle,
            b.angle
        );
        assert!(a.angle.abs() < 10.0, "{cam}: implausible {}", a.angle);
        checked += 1;
    }
    assert!(checked > 0 || std::env::var("CI").is_ok());
}

#[test]
#[ignore]
fn print_stats() {
    for cam in [
        "Canon-EOS_5D_Mark_III.cr2",
        "Fujifilm-X-Pro2-uncompressed.raf",
        "Panasonic-DC-G9.rw2",
        "Sony-ILCE-7M3.arw",
    ] {
        let Some(frame) = preview(cam) else { continue };
        let img = pe_pipeline::render_display(&frame, &Settings::default()).unwrap();
        println!("{cam}: {:?}", pe_pipeline::perspective::line_stats(&img));
    }
}
