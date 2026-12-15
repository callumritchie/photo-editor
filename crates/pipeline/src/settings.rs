//! Develop settings understood by the pipeline.
//!
//! Slider semantics and ranges are this project's own design. Ranges deliberately follow the common
//! conventions of raw editors (stops for exposure, -100..100 for tone sliders, kelvin/tint for white
//! balance) so presets are easy to reason about.

use serde::{Deserialize, Serialize};

/// White balance mode.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
#[serde(tag = "mode", rename_all = "camelCase")]
pub enum WhiteBalance {
    /// Multipliers recorded by the camera.
    #[default]
    AsShot,
    /// Estimated from image content (grey-world over mid-tones).
    Auto,
    /// Explicit correlated colour temperature (kelvin) and tint (see `pe_colour::cct`).
    Custom { temperature: f32, tint: f32 },
}

/// Demosaic algorithm.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum Demosaic {
    /// Best available for the sensor layout (edge-directed for Bayer, colour-difference for others).
    #[default]
    Auto,
    /// Neighbourhood average: fastest, softest. Useful as a reference.
    Fast,
}

/// Colour or black-and-white rendering.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum Treatment {
    #[default]
    Color,
    Monochrome,
}

/// Number of hue bands in the colour mixer and black-and-white mix, in order: red, orange, yellow,
/// green, aqua, blue, purple, magenta.
pub const HUE_BANDS: usize = 8;

/// Colour mixer: per hue band, -100..100 each.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Default)]
#[serde(default, rename_all = "camelCase")]
pub struct Hsl {
    pub hue: [f32; HUE_BANDS],
    pub saturation: [f32; HUE_BANDS],
    pub luminance: [f32; HUE_BANDS],
}

/// One colour-grading region: a tint (hue in degrees 0..360, saturation 0..100) and a luminance
/// shift (-100..100).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, Default)]
#[serde(default, rename_all = "camelCase")]
pub struct GradeWheel {
    pub hue: f32,
    pub saturation: f32,
    pub luminance: f32,
}

/// Colour grading by tonal region.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Grading {
    pub shadows: GradeWheel,
    pub midtones: GradeWheel,
    pub highlights: GradeWheel,
    pub global: GradeWheel,
    /// Overlap between regions, 0..100 (50 = default).
    pub blending: f32,
    /// Moves the shadow/highlight split: - favours shadows, + highlights. -100..100.
    pub balance: f32,
}

impl Default for Grading {
    fn default() -> Self {
        Self {
            shadows: GradeWheel::default(),
            midtones: GradeWheel::default(),
            highlights: GradeWheel::default(),
            global: GradeWheel::default(),
            blending: 50.0,
            balance: 0.0,
        }
    }
}

/// Region (parametric) tone curve: four sliders that lift (+) or lower (-) a band of tones, on
/// display-encoded values. The three splits (percent of the 0..1 range) bound the bands.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct ParametricCurve {
    /// Darkest band (0 .. shadow split). -100..100.
    pub shadows: f32,
    /// Shadow split .. midtone split. -100..100.
    pub darks: f32,
    /// Midtone split .. highlight split. -100..100.
    pub lights: f32,
    /// Highlight split .. 1. -100..100.
    pub highlights: f32,
    /// Band boundaries in percent; kept ordered with a minimum gap.
    pub shadow_split: f32,
    pub midtone_split: f32,
    pub highlight_split: f32,
}

impl Default for ParametricCurve {
    fn default() -> Self {
        Self {
            shadows: 0.0,
            darks: 0.0,
            lights: 0.0,
            highlights: 0.0,
            shadow_split: 25.0,
            midtone_split: 50.0,
            highlight_split: 75.0,
        }
    }
}

impl ParametricCurve {
    /// True when the curve changes nothing.
    pub fn is_neutral(&self) -> bool {
        [self.shadows, self.darks, self.lights, self.highlights]
            .iter()
            .all(|v| v.abs() < 1e-6)
    }
}

/// Calibration: shifts the hue and saturation of the three primaries (red, green, blue) across a
/// broad range of colours, and tints the shadows green (-) or magenta (+). -100..100 each.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Calibration {
    pub red_hue: f32,
    pub red_saturation: f32,
    pub green_hue: f32,
    pub green_saturation: f32,
    pub blue_hue: f32,
    pub blue_saturation: f32,
    pub shadow_tint: f32,
}

/// Capture sharpening.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Sharpening {
    /// 0..150.
    pub amount: f32,
    /// Blur radius in sensor pixels, 0.5..3.
    pub radius: f32,
    /// 0..100: low suppresses halos, high keeps fine texture.
    pub detail: f32,
    /// 0..100: restrict sharpening to edges.
    pub masking: f32,
}

impl Default for Sharpening {
    fn default() -> Self {
        Self {
            amount: 0.0,
            radius: 1.0,
            detail: 25.0,
            masking: 0.0,
        }
    }
}

/// Noise reduction strengths.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct NoiseReduction {
    /// 0..100.
    pub luminance: f32,
    /// 0..100: how much fine luminance detail to keep.
    pub detail: f32,
    /// 0..100.
    pub color: f32,
}

impl Default for NoiseReduction {
    fn default() -> Self {
        Self {
            luminance: 0.0,
            detail: 50.0,
            color: 0.0,
        }
    }
}

/// Post-crop vignette.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Vignette {
    /// -100..100: - darkens the edges, + lightens them.
    pub amount: f32,
    /// 0..100: how far from the centre it starts.
    pub midpoint: f32,
    /// -100..100: - towards a rounded rectangle, + towards a circle.
    pub roundness: f32,
    /// 0..100: softness of the transition.
    pub feather: f32,
    /// 0..100: spare bright areas when darkening.
    pub highlights: f32,
}

impl Default for Vignette {
    fn default() -> Self {
        Self {
            amount: 0.0,
            midpoint: 50.0,
            roundness: 0.0,
            feather: 50.0,
            highlights: 0.0,
        }
    }
}

/// Film-like grain.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Grain {
    /// 0..100.
    pub amount: f32,
    /// 0..100: grain size relative to the image.
    pub size: f32,
    /// 0..100: mix of fine, irregular grain.
    pub roughness: f32,
}

impl Default for Grain {
    fn default() -> Self {
        Self {
            amount: 0.0,
            size: 25.0,
            roughness: 50.0,
        }
    }
}

/// Crop rectangle (fractions of the corrected frame, 0..1) and straighten angle (degrees, -45..45).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Crop {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
    pub angle: f32,
    /// Quarter turns clockwise (0..3), applied on top of the camera's orientation. The crop and angle
    /// above are in the turned (displayed) frame; masks stay in the camera-oriented frame.
    pub rotate: f32,
}

impl Default for Crop {
    fn default() -> Self {
        Self {
            left: 0.0,
            top: 0.0,
            right: 1.0,
            bottom: 1.0,
            angle: 0.0,
            rotate: 0.0,
        }
    }
}

/// Perspective correction.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Transform {
    /// -100..100: + corrects verticals that converge upwards.
    pub vertical: f32,
    /// -100..100.
    pub horizontal: f32,
    /// 50..150 (%).
    pub scale: f32,
}

impl Default for Transform {
    fn default() -> Self {
        Self {
            vertical: 0.0,
            horizontal: 0.0,
            scale: 100.0,
        }
    }
}

/// Whether the lens's calibrated profile (from the lens database) is applied.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum ProfileMode {
    #[default]
    Off,
    On,
}

/// Lens corrections: the lens profile (amounts 0..200 %) and manual corrections (-100..100).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct LensCorrection {
    pub profile: ProfileMode,
    pub profile_distortion: f32,
    pub profile_vignetting: f32,
    /// + corrects barrel distortion, - pincushion.
    pub distortion: f32,
    /// + brightens the corners (corrects lens fall-off).
    pub vignetting: f32,
    /// Lateral chromatic aberration: red/cyan and blue/yellow fringes.
    pub ca_red_cyan: f32,
    pub ca_blue_yellow: f32,
}

impl Default for LensCorrection {
    fn default() -> Self {
        Self {
            profile: ProfileMode::Off,
            profile_distortion: 100.0,
            profile_vignetting: 100.0,
            distortion: 0.0,
            vignetting: 0.0,
            ca_red_cyan: 0.0,
            ca_blue_yellow: 0.0,
        }
    }
}

/// Current rendering algorithm generation.
pub const RENDER_VERSION: u32 = 1;

/// All settings, with defaults that produce a neutral, pleasing render.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    /// Rendering algorithm generation these settings were made with. Lets future algorithm changes keep
    /// existing edits looking the same. Current: [`RENDER_VERSION`].
    pub render_version: u32,
    pub white_balance: WhiteBalance,
    /// Exposure in stops (EV), applied in scene-linear light. Range -5..5.
    pub exposure: f32,
    /// Global contrast around mid-grey. Range -100..100.
    pub contrast: f32,
    /// Brighten (+) or darken (-) bright regions while keeping local detail. Range -100..100.
    pub highlights: f32,
    /// Brighten (+) or darken (-) dark regions while keeping local detail. Range -100..100.
    pub shadows: f32,
    /// Move the white point: + clips earlier (brighter), - holds more highlight range. Range -100..100.
    pub whites: f32,
    /// Move the black point: - crushes, + lifts. Range -100..100.
    pub blacks: f32,
    /// Point curve on display-encoded values, as (input, output) pairs on 0..255. Empty = identity.
    pub tone_curve: Vec<[f32; 2]>,
    /// Region curve, applied before the point curve.
    pub parametric: ParametricCurve,
    /// Per-channel point curves (0..255 pairs, empty = identity), applied after the point curve to the
    /// encoded red, green and blue values.
    pub tone_curve_red: Vec<[f32; 2]>,
    pub tone_curve_green: Vec<[f32; 2]>,
    pub tone_curve_blue: Vec<[f32; 2]>,
    /// Fine detail: + enhances, - smooths. -100..100.
    pub texture: f32,
    /// Midtone local contrast: + adds punch, - softens. -100..100.
    pub clarity: f32,
    /// Remove (+) or add (-) atmospheric haze. -100..100.
    pub dehaze: f32,
    /// Boost (+) or mute (-) colour, mostly in less saturated areas and sparing skin. -100..100.
    pub vibrance: f32,
    /// Colour intensity of everything equally. -100..100 (-100 = greyscale).
    pub saturation: f32,
    pub hsl: Hsl,
    pub treatment: Treatment,
    /// Black-and-white mix: how light each hue band becomes in monochrome. -100..100 each.
    pub bw_mix: [f32; HUE_BANDS],
    pub grading: Grading,
    pub calibration: Calibration,
    pub sharpening: Sharpening,
    pub noise_reduction: NoiseReduction,
    pub vignette: Vignette,
    pub grain: Grain,
    pub crop: Crop,
    pub transform: Transform,
    pub lens: LensCorrection,
    /// Local adjustments, applied in order.
    pub masks: Vec<crate::masks::Mask>,
    /// Mask images referenced by raster components (subject / sky). Supplied by the catalog or the
    /// app; not part of the settings JSON (masks refer to them by id).
    #[serde(skip)]
    pub rasters: crate::masks::Rasters,
    pub demosaic: Demosaic,
    /// Apply the camera orientation (rotate/flip) to the output.
    pub apply_orientation: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            render_version: RENDER_VERSION,
            white_balance: WhiteBalance::AsShot,
            exposure: 0.0,
            contrast: 0.0,
            highlights: 0.0,
            shadows: 0.0,
            whites: 0.0,
            blacks: 0.0,
            tone_curve: Vec::new(),
            parametric: ParametricCurve::default(),
            tone_curve_red: Vec::new(),
            tone_curve_green: Vec::new(),
            tone_curve_blue: Vec::new(),
            texture: 0.0,
            clarity: 0.0,
            dehaze: 0.0,
            vibrance: 0.0,
            saturation: 0.0,
            hsl: Hsl::default(),
            treatment: Treatment::Color,
            bw_mix: [0.0; HUE_BANDS],
            grading: Grading::default(),
            sharpening: Sharpening::default(),
            noise_reduction: NoiseReduction::default(),
            vignette: Vignette::default(),
            grain: Grain::default(),
            calibration: Calibration::default(),
            crop: Crop::default(),
            transform: Transform::default(),
            lens: LensCorrection::default(),
            masks: Vec::new(),
            rasters: Default::default(),
            demosaic: Demosaic::Auto,
            apply_orientation: true,
        }
    }
}

impl Settings {
    /// Clamp all values into their documented ranges.
    pub fn clamped(mut self) -> Self {
        self.exposure = self.exposure.clamp(-5.0, 5.0);
        let g = &mut self.grading;
        let mut pm100: Vec<&mut f32> = vec![
            &mut self.contrast,
            &mut self.highlights,
            &mut self.shadows,
            &mut self.whites,
            &mut self.blacks,
            &mut self.texture,
            &mut self.clarity,
            &mut self.dehaze,
            &mut self.vibrance,
            &mut self.saturation,
            &mut g.balance,
        ];
        pm100.extend(self.hsl.hue.iter_mut());
        pm100.extend(self.hsl.saturation.iter_mut());
        pm100.extend(self.hsl.luminance.iter_mut());
        pm100.extend(self.bw_mix.iter_mut());
        for v in pm100 {
            *v = v.clamp(-100.0, 100.0);
        }
        g.blending = g.blending.clamp(0.0, 100.0);
        let sh = &mut self.sharpening;
        sh.amount = sh.amount.clamp(0.0, 150.0);
        sh.radius = sh.radius.clamp(0.5, 3.0);
        sh.detail = sh.detail.clamp(0.0, 100.0);
        sh.masking = sh.masking.clamp(0.0, 100.0);
        let v = &mut self.vignette;
        v.amount = v.amount.clamp(-100.0, 100.0);
        v.roundness = v.roundness.clamp(-100.0, 100.0);
        for x in [&mut v.midpoint, &mut v.feather, &mut v.highlights] {
            *x = x.clamp(0.0, 100.0);
        }
        let gr = &mut self.grain;
        for x in [&mut gr.amount, &mut gr.size, &mut gr.roughness] {
            *x = x.clamp(0.0, 100.0);
        }
        let c = &mut self.crop;
        for x in [&mut c.left, &mut c.top, &mut c.right, &mut c.bottom] {
            *x = x.clamp(0.0, 1.0);
        }
        if c.right - c.left < 0.01 || c.bottom - c.top < 0.01 {
            *c = Crop {
                angle: c.angle,
                rotate: c.rotate,
                ..Crop::default()
            };
        }
        c.angle = c.angle.clamp(-45.0, 45.0);
        c.rotate = if c.rotate.is_finite() {
            (c.rotate.round() as i32).rem_euclid(4) as f32
        } else {
            0.0
        };
        let t = &mut self.transform;
        t.vertical = t.vertical.clamp(-100.0, 100.0);
        t.horizontal = t.horizontal.clamp(-100.0, 100.0);
        t.scale = t.scale.clamp(50.0, 150.0);
        let l = &mut self.lens;
        for x in [
            &mut l.distortion,
            &mut l.vignetting,
            &mut l.ca_red_cyan,
            &mut l.ca_blue_yellow,
        ] {
            *x = x.clamp(-100.0, 100.0);
        }
        l.profile_distortion = l.profile_distortion.clamp(0.0, 200.0);
        l.profile_vignetting = l.profile_vignetting.clamp(0.0, 200.0);
        for m in &mut self.masks {
            m.amount = m.amount.clamp(0.0, 100.0);
            let a = &mut m.adjust;
            a.exposure = a.exposure.clamp(-4.0, 4.0);
            for v in [
                &mut a.temperature,
                &mut a.tint,
                &mut a.contrast,
                &mut a.highlights,
                &mut a.shadows,
                &mut a.whites,
                &mut a.blacks,
                &mut a.texture,
                &mut a.clarity,
                &mut a.saturation,
                &mut a.dehaze,
                &mut a.sharpness,
            ] {
                *v = v.clamp(-100.0, 100.0);
            }
            a.noise = a.noise.clamp(0.0, 100.0);
        }
        let n = &mut self.noise_reduction;
        for v in [&mut n.luminance, &mut n.detail, &mut n.color] {
            *v = v.clamp(0.0, 100.0);
        }
        for w in [
            &mut g.shadows,
            &mut g.midtones,
            &mut g.highlights,
            &mut g.global,
        ] {
            w.hue = w.hue.rem_euclid(360.0);
            w.saturation = w.saturation.clamp(0.0, 100.0);
            w.luminance = w.luminance.clamp(-100.0, 100.0);
        }
        if let WhiteBalance::Custom { temperature, tint } = &mut self.white_balance {
            *temperature = temperature.clamp(pe_colour::cct::T_MIN, pe_colour::cct::T_MAX);
            *tint = tint.clamp(-150.0, 150.0);
        }
        for curve in [
            &mut self.tone_curve,
            &mut self.tone_curve_red,
            &mut self.tone_curve_green,
            &mut self.tone_curve_blue,
        ] {
            for p in curve.iter_mut() {
                p[0] = p[0].clamp(0.0, 255.0);
                p[1] = p[1].clamp(0.0, 255.0);
            }
        }
        let cal = &mut self.calibration;
        for v in [
            &mut cal.red_hue,
            &mut cal.red_saturation,
            &mut cal.green_hue,
            &mut cal.green_saturation,
            &mut cal.blue_hue,
            &mut cal.blue_saturation,
            &mut cal.shadow_tint,
        ] {
            *v = v.clamp(-100.0, 100.0);
        }
        let pc = &mut self.parametric;
        for v in [
            &mut pc.shadows,
            &mut pc.darks,
            &mut pc.lights,
            &mut pc.highlights,
        ] {
            *v = v.clamp(-100.0, 100.0);
        }
        // Splits ordered, each band at least 5 % wide.
        const GAP: f32 = 5.0;
        pc.shadow_split = pc.shadow_split.clamp(GAP, 100.0 - 3.0 * GAP);
        pc.midtone_split = pc
            .midtone_split
            .clamp(pc.shadow_split + GAP, 100.0 - 2.0 * GAP);
        pc.highlight_split = pc
            .highlight_split
            .clamp(pc.midtone_split + GAP, 100.0 - GAP);
        self
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn json_roundtrip_and_defaults() {
        let s: Settings = serde_json::from_str(r#"{"exposure": 0.5, "whiteBalance": {"mode": "custom", "temperature": 5200, "tint": 8}}"#).unwrap();
        assert_eq!(s.exposure, 0.5);
        assert_eq!(s.contrast, 0.0);
        assert_eq!(
            s.white_balance,
            WhiteBalance::Custom {
                temperature: 5200.0,
                tint: 8.0
            }
        );
        let back: Settings = serde_json::from_str(&serde_json::to_string(&s).unwrap()).unwrap();
        assert_eq!(back, s);
    }
}
