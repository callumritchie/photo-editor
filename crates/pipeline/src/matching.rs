//! Match exposure and white balance across photos ("Match across a set").
//!
//! The brightness and colour balance of a region (faces, or the whole frame) are measured on the
//! rendered picture, so whatever else a photo's settings do is taken into account. A target photo's
//! exposure and custom white balance are then adjusted by a few Newton steps until its region measures
//! like the reference's. Only `exposure` and `white_balance` are changed; nothing is painted.
//!
//! Work at preview size (the caller passes a frame from [`crate::prepare_preview`], ~256 px) so each
//! step is a few milliseconds.

use pe_raw::RawFrame;
use serde::{Deserialize, Serialize};

use crate::settings::{Crop, Settings, WhiteBalance};
use crate::{render_display, wb, RenderError};

/// A rectangle in fractions of the oriented, uncropped frame (origin top left).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Region {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Region {
    pub const FULL: Region = Region {
        x: 0.0,
        y: 0.0,
        w: 1.0,
        h: 1.0,
    };
}

/// How a region looks: log2 mean luminance and log chromaticity (ln R/G, ln B/G) of the rendered
/// output, ignoring clipped and near-black pixels.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Look {
    pub log_luma: f32,
    pub rg: f32,
    pub bg: f32,
}

/// New settings values that make a photo match the reference.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchResult {
    pub exposure: f32,
    pub temperature: f32,
    pub tint: f32,
    /// How far the result still is from the reference (0 = exact): luminance stops plus chroma error.
    pub residual: f32,
}

fn measure_settings(s: &Settings) -> Settings {
    Settings {
        crop: Crop::default(),
        ..s.clone()
    }
}

/// Measure `regions` (their union) of the picture `settings` produce.
pub fn measure(
    frame: &RawFrame,
    settings: &Settings,
    regions: &[Region],
) -> Result<Option<Look>, RenderError> {
    let img = render_display(frame, &measure_settings(settings))?;
    let regions: &[Region] = if regions.is_empty() {
        &[Region::FULL]
    } else {
        regions
    };
    let (w, h) = (img.width, img.height);
    let mut sum = [0.0f64; 3];
    let mut n = 0.0f64;
    for r in regions {
        let x0 = ((r.x.clamp(0.0, 1.0) * w as f32) as usize).min(w.saturating_sub(1));
        let y0 = ((r.y.clamp(0.0, 1.0) * h as f32) as usize).min(h.saturating_sub(1));
        let x1 = (((r.x + r.w).clamp(0.0, 1.0) * w as f32).ceil() as usize).clamp(x0 + 1, w);
        let y1 = (((r.y + r.h).clamp(0.0, 1.0) * h as f32).ceil() as usize).clamp(y0 + 1, h);
        for y in y0..y1 {
            for x in x0..x1 {
                let p = &img.data[(y * w + x) * 3..(y * w + x) * 3 + 3];
                if p.iter().any(|v| *v >= 0.98) || p.iter().all(|v| *v < 0.003) {
                    continue;
                }
                for c in 0..3 {
                    sum[c] += p[c].max(1e-5) as f64;
                }
                n += 1.0;
            }
        }
    }
    if n < 16.0 {
        return Ok(None);
    }
    let m = sum.map(|v| (v / n) as f32);
    let luma = 0.2627 * m[0] + 0.678 * m[1] + 0.0593 * m[2];
    Ok(Some(Look {
        log_luma: luma.max(1e-6).log2(),
        rg: (m[0] / m[1]).ln(),
        bg: (m[2] / m[1]).ln(),
    }))
}

/// The custom white balance a photo currently renders with (as-shot and auto start from as shot).
pub fn current_wb(frame: &RawFrame, s: &Settings) -> (f32, f32) {
    match s.white_balance {
        WhiteBalance::Custom { temperature, tint } => (temperature, tint),
        _ => wb::temperature_of(&frame.xyz_to_cam, frame.wb).unwrap_or((5500.0, 0.0)),
    }
}

fn with(s: &Settings, exposure: f32, mired: f32, tint: f32) -> Settings {
    let t = (1e6 / mired).clamp(pe_colour::cct::T_MIN, pe_colour::cct::T_MAX);
    Settings {
        exposure: exposure.clamp(-5.0, 5.0),
        white_balance: WhiteBalance::Custom {
            temperature: t,
            tint: tint.clamp(-150.0, 150.0),
        },
        ..s.clone()
    }
}

/// Adjust exposure and white balance of the photo in `frame` (with `settings`) so its `regions`
/// look like `reference`. Returns `None` when the region has too few usable pixels.
pub fn match_look(
    frame: &RawFrame,
    settings: &Settings,
    regions: &[Region],
    reference: Look,
) -> Result<Option<MatchResult>, RenderError> {
    let (t0, tint0) = current_wb(frame, settings);
    let mut e = settings.exposure;
    let mut mired = 1e6 / t0;
    let mut tint = tint0;
    let Some(mut look) = measure(frame, &with(settings, e, mired, tint), regions)? else {
        return Ok(None);
    };
    for _ in 0..4 {
        // Exposure: output luminance is close to proportional to 2^exposure in the mid-tones.
        e = (e + (reference.log_luma - look.log_luma)).clamp(-5.0, 5.0);
        let Some(l) = measure(frame, &with(settings, e, mired, tint), regions)? else {
            return Ok(None);
        };
        look = l;
        // White balance: one Newton step on (mired, tint) with a finite-difference Jacobian.
        let (dm, dt) = (10.0, 4.0);
        let Some(a) = measure(frame, &with(settings, e, mired + dm, tint), regions)? else {
            return Ok(None);
        };
        let Some(b) = measure(frame, &with(settings, e, mired, tint + dt), regions)? else {
            return Ok(None);
        };
        let j = [
            [(a.rg - look.rg) / dm, (b.rg - look.rg) / dt],
            [(a.bg - look.bg) / dm, (b.bg - look.bg) / dt],
        ];
        let det = j[0][0] * j[1][1] - j[0][1] * j[1][0];
        if det.abs() > 1e-9 {
            let (r0, r1) = (reference.rg - look.rg, reference.bg - look.bg);
            let step_m = (j[1][1] * r0 - j[0][1] * r1) / det;
            let step_t = (-j[1][0] * r0 + j[0][0] * r1) / det;
            mired = (mired + step_m.clamp(-80.0, 80.0))
                .clamp(1e6 / pe_colour::cct::T_MAX, 1e6 / pe_colour::cct::T_MIN);
            tint = (tint + step_t.clamp(-40.0, 40.0)).clamp(-150.0, 150.0);
        }
        let Some(l) = measure(frame, &with(settings, e, mired, tint), regions)? else {
            return Ok(None);
        };
        look = l;
    }
    let residual = (reference.log_luma - look.log_luma).abs()
        + (reference.rg - look.rg).hypot(reference.bg - look.bg);
    Ok(Some(MatchResult {
        exposure: e,
        temperature: (1e6 / mired).clamp(pe_colour::cct::T_MIN, pe_colour::cct::T_MAX),
        tint,
        residual,
    }))
}
