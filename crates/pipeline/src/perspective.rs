//! auto perspective and crop suggestions.
//!
//! This module measures the straight lines of the rendered picture (edge orientation weighted by edge
//! strength, the structure-tensor approach) and steps the straighten angle (and, for "vertical", the
//! vertical perspective) until near-horizontal lines are level and near-vertical lines are upright.
//! Measuring the render makes it independent of how the geometry sliders are defined. The results are
//! ordinary slider values for the photographer to accept or not.
//!
//! Crop suggestions rank windows of common aspect ratios by how well they keep the salient region
//! (from photo analysis) and place it on a rule-of-thirds point.

use pe_raw::RawFrame;
use serde::{Deserialize, Serialize};

use crate::settings::{Crop, Settings};
use crate::{render_display, RenderError, RgbImage};

/// Line orientation statistics of a picture, in degrees.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LineStats {
    /// Weighted median deviation of near-horizontal lines from level (+ = rising to the right).
    pub horizontal_tilt: Option<f32>,
    /// Weighted median deviation of near-vertical lines from upright (+ = leaning right at the top).
    pub vertical_tilt: Option<f32>,
    /// Lean of verticals on the right half minus the left half (+ = verticals converge upwards).
    pub convergence: Option<f32>,
}

fn median_of(v: &mut [(f32, f32)]) -> Option<f32> {
    let total: f32 = v.iter().map(|x| x.1).sum();
    if total <= 0.0 {
        return None;
    }
    v.sort_by(|a, b| a.0.total_cmp(&b.0));
    let mut acc = 0.0;
    for (x, w) in v.iter() {
        acc += w;
        if acc >= total / 2.0 {
            return Some(*x);
        }
    }
    v.last().map(|x| x.0)
}

/// Weighted median, if the lines agree: at least 20 cells and a weighted median absolute deviation
/// under 2°. Texture and curves give scattered orientations; they shouldn't produce a suggestion.
fn weighted_median(mut v: Vec<(f32, f32)>) -> Option<f32> {
    if v.len() < 20 {
        return None;
    }
    let m = median_of(&mut v)?;
    let mut dev: Vec<(f32, f32)> = v.iter().map(|(x, w)| ((x - m).abs(), *w)).collect();
    let mad = median_of(&mut dev)?;
    (mad < 2.0).then_some(m)
}

/// Measure line orientations. Only strong, locally consistent edges within 20° of horizontal or
/// vertical count, so texture and diagonals don't vote.
pub fn line_stats(img: &RgbImage) -> LineStats {
    let (w, h) = (img.width, img.height);
    if w < 16 || h < 16 {
        return LineStats::default();
    }
    let lum: Vec<f32> = img
        .data
        .as_chunks::<3>()
        .0
        .iter()
        .map(|p| 0.2627 * p[0] + 0.678 * p[1] + 0.0593 * p[2])
        .map(|y| y.max(0.0).powf(1.0 / 2.2))
        .collect();
    let at = |x: usize, y: usize| lum[y * w + x];
    // Structure tensor of Sobel gradients over 5x5 blocks.
    let (mut hor, mut ver_l, mut ver_r, mut ver) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    let mut mags = Vec::new();
    let step = 8;
    let mut cells = Vec::new();
    for by in (2..h - 3).step_by(step) {
        for bx in (2..w - 3).step_by(step) {
            let (mut jxx, mut jyy, mut jxy) = (0.0f32, 0.0f32, 0.0f32);
            for y in by..(by + step).min(h - 2) {
                for x in bx..(bx + step).min(w - 2) {
                    let gx = at(x + 1, y - 1) + 2.0 * at(x + 1, y) + at(x + 1, y + 1)
                        - at(x - 1, y - 1)
                        - 2.0 * at(x - 1, y)
                        - at(x - 1, y + 1);
                    let gy = at(x - 1, y + 1) + 2.0 * at(x, y + 1) + at(x + 1, y + 1)
                        - at(x - 1, y - 1)
                        - 2.0 * at(x, y - 1)
                        - at(x + 1, y - 1);
                    jxx += gx * gx;
                    jyy += gy * gy;
                    jxy += gx * gy;
                }
            }
            let tr = jxx + jyy;
            let det_term = ((jxx - jyy).powi(2) + 4.0 * jxy * jxy).sqrt();
            let coherence = if tr > 1e-9 { det_term / tr } else { 0.0 };
            // Gradient direction; the edge (line) runs perpendicular to it.
            let grad = 0.5 * (2.0 * jxy).atan2(jxx - jyy);
            mags.push(tr);
            cells.push((bx, by, tr, coherence, grad));
        }
    }
    let mut sorted = mags.clone();
    sorted.sort_by(|a, b| a.total_cmp(b));
    let thresh = sorted[(sorted.len() as f32 * 0.85) as usize].max(1e-6);
    for (bx, by, tr, coherence, grad) in cells {
        if tr < thresh || coherence < 0.75 {
            continue;
        }
        // Ignore the outer 15%: straightening leaves rotated frame edges there, which are strong
        // straight lines at exactly the rotation angle.
        if bx < w * 15 / 100 || bx > w * 85 / 100 || by < h * 15 / 100 || by > h * 85 / 100 {
            continue;
        }
        let line = (grad.to_degrees() + 90.0).rem_euclid(180.0); // 0 = horizontal, 90 = vertical
        let wgt = tr * coherence;
        // Image y grows downwards, so a line at +a degrees here falls to the right; flip to "rises".
        if !(20.0..=160.0).contains(&line) {
            let dev = if line > 90.0 { line - 180.0 } else { line };
            hor.push((-dev, wgt));
        } else if (70.0..110.0).contains(&line) {
            let dev = line - 90.0; // + = top leans left in image coordinates
            let lean = -dev;
            ver.push((lean, wgt));
            if bx < w / 2 {
                ver_l.push((lean, wgt));
            } else {
                ver_r.push((lean, wgt));
            }
        }
    }
    let convergence = match (weighted_median(ver_l), weighted_median(ver_r)) {
        (Some(l), Some(r)) => Some(l - r),
        _ => None,
    };
    LineStats {
        horizontal_tilt: weighted_median(hor),
        vertical_tilt: weighted_median(ver),
        convergence,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PerspectiveMode {
    /// Straighten: verticals upright, or the horizon level when there are no verticals.
    Level,
    /// Make vertical lines upright: straighten plus vertical perspective.
    Vertical,
}

/// Straighten angle and vertical perspective that make the picture upright.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PerspectiveResult {
    pub angle: f32,
    pub vertical: f32,
    /// Remaining tilt in degrees after the correction.
    pub residual: f32,
}

fn measure(frame: &RawFrame, s: &Settings) -> Result<LineStats, RenderError> {
    let s = Settings {
        crop: Crop {
            angle: s.crop.angle,
            ..Crop::default()
        },
        ..s.clone()
    };
    Ok(line_stats(&render_display(frame, &s)?))
}

/// Suggest a straighten angle (and vertical perspective for [`PerspectiveMode::Vertical`]). Work on a
/// preview-sized frame. `None` when the picture has too few straight lines to judge.
pub fn suggest_perspective(
    frame: &RawFrame,
    settings: &Settings,
    mode: PerspectiveMode,
) -> Result<Option<PerspectiveResult>, RenderError> {
    let mut s = settings.clone();
    // Horizontals recede in perspective (a countertop at an angle), verticals mostly don't, so the
    // verticals decide unless the horizontals agree with them or there are no verticals (a horizon).
    let tilt = |st: &LineStats| match (st.horizontal_tilt, st.vertical_tilt) {
        (Some(h), Some(v)) if mode == PerspectiveMode::Level && (h - v).abs() < 1.5 => {
            Some((h + v) / 2.0)
        }
        (_, Some(v)) => Some(v),
        (h, None) => h,
    };
    let mut st = measure(frame, &s)?;
    let Some(mut t) = tilt(&st) else {
        return Ok(None);
    };
    // Rotating by `a` turns a line's tilt by about -a (or +a, depending on the convention), so take a
    // secant step from two measurements instead of assuming the sign.
    let mut prev: Option<(f32, f32)> = None;
    for _ in 0..6 {
        if t.abs() < 0.05 {
            break;
        }
        let a = s.crop.angle;
        // First a 1° probe to learn which way rotation moves the lines, then secant steps.
        let next = match prev {
            Some((pa, pt)) if (t - pt).abs() > 1e-3 => {
                let slope = (t - pt) / (a - pa);
                if slope.abs() < 0.2 {
                    a - t
                } else {
                    a - t / slope
                }
            }
            _ => a - t.signum(),
        };
        prev = Some((a, t));
        s.crop.angle = next.clamp(a - 15.0, a + 15.0).clamp(-45.0, 45.0);
        st = measure(frame, &s)?;
        let Some(nt) = tilt(&st) else { break };
        t = nt;
    }
    if mode == PerspectiveMode::Vertical {
        if let Some(mut c) = st.convergence {
            let mut prev: Option<(f32, f32)> = None;
            for _ in 0..5 {
                if c.abs() < 0.1 {
                    break;
                }
                let v = s.transform.vertical;
                // Start with a small probe whose sign we learn from the measured response.
                let next = match prev {
                    Some((pv, pc)) if (c - pc).abs() > 1e-3 => v - c * (v - pv) / (c - pc),
                    _ => v + c.signum() * 10.0,
                };
                prev = Some((v, c));
                s.transform.vertical = next.clamp(-100.0, 100.0);
                let Some(nc) = measure(frame, &s)?.convergence else {
                    break;
                };
                c = nc;
            }
        }
    }
    let residual = tilt(&measure(frame, &s)?).unwrap_or(0.0).abs();
    Ok(Some(PerspectiveResult {
        angle: s.crop.angle,
        vertical: s.transform.vertical,
        residual,
    }))
}

/// A crop window suggestion (fractions of the frame).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CropSuggestion {
    pub aspect: String,
    pub crop: Crop,
    pub score: f32,
}

/// Crop windows of common aspects ranked by keeping the salient box (x, y, w, h in frame fractions)
/// and putting its centre on a third. `frame_aspect` is width / height of the oriented frame.
pub fn suggest_crops(frame_aspect: f32, salient: Option<[f32; 4]>) -> Vec<CropSuggestion> {
    let sal = salient.unwrap_or([0.25, 0.25, 0.5, 0.5]);
    let (scx, scy) = (sal[0] + sal[2] / 2.0, sal[1] + sal[3] / 2.0);
    let landscape = frame_aspect >= 1.0;
    let mut aspects: Vec<(&str, f32)> = vec![("Original", frame_aspect), ("1:1", 1.0)];
    if landscape {
        aspects.extend([("16:9", 16.0 / 9.0), ("3:2", 1.5), ("4:3", 4.0 / 3.0)]);
    } else {
        aspects.extend([("4:5", 0.8), ("2:3", 2.0 / 3.0), ("3:4", 0.75)]);
    }
    let mut out = Vec::new();
    for (label, a) in aspects {
        // Largest window of aspect `a` (in pixels) inside the frame, in frame fractions.
        let (fw, fh) = if a >= frame_aspect {
            (1.0, frame_aspect / a)
        } else {
            (a / frame_aspect, 1.0)
        };
        for scale in [1.0f32, 0.85] {
            let (w, h) = (fw * scale, fh * scale);
            // Put the salient centre on the nearest third of this window, then clamp to the frame.
            let tx = if scx < 0.5 { w / 3.0 } else { 2.0 * w / 3.0 };
            let ty = if scy < 0.5 { h / 3.0 } else { 2.0 * h / 3.0 };
            let left = (scx - tx).clamp(0.0, 1.0 - w);
            let top = (scy - ty).clamp(0.0, 1.0 - h);
            // How much of the salient box survives, and how close its centre lands to a third.
            let ix = (sal[0] + sal[2]).min(left + w) - sal[0].max(left);
            let iy = (sal[1] + sal[3]).min(top + h) - sal[1].max(top);
            let keep = (ix.max(0.0) * iy.max(0.0)) / (sal[2] * sal[3]).max(1e-6);
            let (cx, cy) = ((scx - left) / w, (scy - top) / h);
            let third = [1.0 / 3.0, 2.0 / 3.0];
            let dist = third.iter().map(|t| (cx - t).abs()).fold(1.0f32, f32::min)
                + third.iter().map(|t| (cy - t).abs()).fold(1.0f32, f32::min);
            let score = keep * 2.0 - dist + w * h * 0.5
                - if label == "Original" && scale == 1.0 {
                    1.0
                } else {
                    0.0
                };
            out.push(CropSuggestion {
                aspect: label.to_string(),
                crop: Crop {
                    left,
                    top,
                    right: left + w,
                    bottom: top + h,
                    angle: 0.0,
                    rotate: 0.0,
                },
                score,
            });
        }
    }
    out.sort_by(|a, b| b.score.total_cmp(&a.score));
    // One suggestion per aspect, best three.
    let mut seen = Vec::new();
    out.retain(|c| {
        let new = !seen.contains(&c.aspect);
        if new {
            seen.push(c.aspect.clone());
        }
        new
    });
    out.truncate(3);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Stripes tilted by `deg` (rising to the right), drawn anti-aliased.
    fn stripes(deg: f32) -> RgbImage {
        let (w, h) = (256usize, 192usize);
        let t = deg.to_radians();
        let mut data = Vec::with_capacity(w * h * 3);
        for y in 0..h {
            for x in 0..w {
                // Distance along the normal of lines rising at angle t (image y down).
                let d = (x as f32) * t.sin() + (y as f32) * t.cos();
                let v = 0.45 + 0.35 * (d / 16.0 * std::f32::consts::TAU).sin();
                data.extend([v, v, v]);
            }
        }
        RgbImage {
            width: w,
            height: h,
            data,
        }
    }

    #[test]
    fn measures_tilt_sign_and_size() {
        for deg in [-4.0f32, -1.5, 0.0, 2.0, 5.0] {
            let st = line_stats(&stripes(deg));
            let t = st.horizontal_tilt.expect("lines found");
            assert!((t - deg).abs() < 0.6, "tilt {deg}: measured {t}");
        }
    }

    #[test]
    fn crops_keep_the_subject_on_a_third() {
        let c = suggest_crops(1.5, Some([0.55, 0.3, 0.2, 0.3]));
        assert!(!c.is_empty() && c.len() <= 3);
        for s in &c {
            assert!(
                s.crop.left >= 0.0
                    && s.crop.right <= 1.0 + 1e-6
                    && s.crop.top >= 0.0
                    && s.crop.bottom <= 1.0 + 1e-6
            );
            let keep_x = s.crop.left <= 0.55 && s.crop.right >= 0.75;
            assert!(keep_x, "{} crops the subject", s.aspect);
        }
        let portrait = suggest_crops(0.67, None);
        assert!(portrait
            .iter()
            .all(|c| ["Original", "1:1", "4:5", "2:3", "3:4"].contains(&c.aspect.as_str())));
    }
}
