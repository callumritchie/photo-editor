//! Match across a set: a photo knocked off in exposure and white balance is brought back to match
//! its own reference render, on real raws.
use std::path::PathBuf;

use pe_pipeline::matching::{match_look, measure, Region};
use pe_pipeline::settings::WhiteBalance;
use pe_pipeline::Settings;

fn preview(name: &str) -> Option<pe_raw::RawFrame> {
    let raw = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../fixtures/raw")
        .join(name);
    raw.exists()
        .then(|| pe_pipeline::prepare_preview(&pe_raw::decode_file(&raw).unwrap(), 256))
}

fn custom(exposure: f32, temperature: f32, tint: f32) -> Settings {
    Settings {
        exposure,
        white_balance: WhiteBalance::Custom { temperature, tint },
        ..Settings::default()
    }
}

#[test]
fn recovers_exposure_and_white_balance() {
    let mut checked = 0;
    for cam in [
        "Nikon-D750.nef",
        "Canon-EOS_R6.cr3",
        "Fujifilm-X-T3.raf",
        "Sony-ILCE-7M3.arw",
    ] {
        let Some(frame) = preview(cam) else { continue };
        let reference = measure(&frame, &custom(0.0, 5000.0, 0.0), &[])
            .unwrap()
            .unwrap();
        let off = custom(-1.0, 7000.0, 20.0);
        let m = match_look(&frame, &off, &[], reference).unwrap().unwrap();
        assert!(
            (m.exposure - 0.0).abs() < 0.15,
            "{cam}: exposure {}",
            m.exposure
        );
        // Judge white balance in mireds (how far apart colours look), not kelvin.
        let dm = (1e6 / m.temperature - 1e6 / 5000.0).abs();
        assert!(
            dm < 12.0,
            "{cam}: temperature {} ({dm:.1} mired off)",
            m.temperature
        );
        assert!(m.tint.abs() < 6.0, "{cam}: tint {}", m.tint);
        assert!(m.residual < 0.05, "{cam}: residual {}", m.residual);
        checked += 1;
    }
    assert!(
        checked > 0 || std::env::var("CI").is_ok(),
        "no sample raws found"
    );
}

#[test]
fn a_region_is_matched_not_the_frame() {
    let Some(frame) = preview("Nikon-D750.nef") else {
        return;
    };
    let centre = Region {
        x: 0.35,
        y: 0.35,
        w: 0.3,
        h: 0.3,
    };
    let whole = measure(&frame, &Settings::default(), &[]).unwrap().unwrap();
    let part = measure(&frame, &Settings::default(), &[centre])
        .unwrap()
        .unwrap();
    assert_ne!(whole, part);
}
