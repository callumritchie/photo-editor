//! Editing presets, our preset file format, and importing Adobe-style XMP presets.
//!
//! **`.pepreset`** (our own, exact): JSON `{"format": "photo-editor-preset", "version": 1, "name",
//! "folder"?, "groups", "settings"}` where `settings` holds only the included groups' keys.
//!
//! **Adobe-style `.xmp` presets** (best effort): the `crs:` values of the XMP description are mapped
//! onto our settings by this project's own table ([`map_xmp`]). Our controls are implemented
//! differently, so the result looks similar rather than identical; values with no counterpart are
//! reported back.

use pe_develop::{canonical_json, Group};
use pe_pipeline::{ProfileMode, Settings, Treatment, WhiteBalance, HUE_BANDS};
use rusqlite::params;
use serde::Serialize;

use crate::develop::Preset;
use crate::time::now_ms;
use crate::{Catalog, CatalogError, Result};

pub const FORMAT: &str = "photo-editor-preset";
pub const VERSION: u32 = 1;

/// The outcome of importing one preset file.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedPreset {
    pub preset: Preset,
    /// Plain-language names of what was carried over (the preset's groups).
    pub applied: Vec<String>,
    /// Plain-language names of settings carried over onto a different control here (XMP only),
    /// e.g. "Split toning (as Color Grading)".
    pub approximated: Vec<String>,
    /// Plain-language names of settings with no counterpart here (XMP only), e.g. "Defringe".
    pub left_out: Vec<String>,
    /// The raw `crs:` names behind `left_out`, for diagnostics.
    pub unmapped: Vec<String>,
}

/// Kind of a preset file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PresetFile {
    Ours,
    Xmp,
}

impl PresetFile {
    /// By extension (`pepreset`, `xmp`), falling back to sniffing the text.
    pub fn detect(name: &str, text: &str) -> PresetFile {
        let lower = name.to_lowercase();
        if lower.ends_with(".xmp")
            || (!lower.ends_with(".pepreset") && text.trim_start().starts_with('<'))
        {
            PresetFile::Xmp
        } else {
            PresetFile::Ours
        }
    }
}

fn invalid(msg: impl Into<String>) -> CatalogError {
    CatalogError::Invalid(msg.into())
}

/// Only the keys of `groups` from `s`, as a JSON object.
fn partial_json(s: &Settings, groups: &[Group]) -> serde_json::Map<String, serde_json::Value> {
    let full = serde_json::to_value(s).expect("settings serialise");
    let mut out = serde_json::Map::new();
    for g in groups {
        for k in g.keys() {
            if let Some(v) = full.get(*k) {
                out.insert((*k).to_string(), v.clone());
            }
        }
    }
    out
}

impl Catalog {
    fn preset_name_taken(&self, name: &str, except: Option<i64>) -> Result<bool> {
        let id: Option<i64> = rusqlite::OptionalExtension::optional(self.conn.query_row(
            "SELECT id FROM presets WHERE name = ?1",
            [name],
            |r| r.get(0),
        ))?;
        Ok(id.is_some_and(|i| Some(i) != except))
    }

    /// A free name based on `name`: itself, else "name (2)", "name (3)", ...
    fn free_preset_name(&self, name: &str) -> Result<String> {
        let base = name.trim();
        if !self.preset_name_taken(base, None)? {
            return Ok(base.to_string());
        }
        for n in 2.. {
            let candidate = format!("{base} ({n})");
            if !self.preset_name_taken(&candidate, None)? {
                return Ok(candidate);
            }
        }
        unreachable!()
    }

    fn insert_preset(
        &mut self,
        name: &str,
        folder: &str,
        groups: &[Group],
        settings: &Settings,
    ) -> Result<Preset> {
        if name.trim().is_empty() || groups.is_empty() {
            return Err(invalid("a preset needs a name and at least one group"));
        }
        let groups_json = serde_json::to_string(groups).map_err(|e| invalid(e.to_string()))?;
        self.conn.execute(
            "INSERT INTO presets (uuid, name, folder, groups, settings, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
            params![uuid::Uuid::new_v4().to_string(), name.trim(), folder.trim(), groups_json, canonical_json(settings), now_ms()],
        )?;
        self.preset(self.conn.last_insert_rowid())
    }

    /// Put a preset in a folder ("" takes it out of any folder).
    pub fn set_preset_folder(&mut self, id: i64, folder: &str) -> Result<Preset> {
        self.preset(id)?;
        self.conn.execute(
            "UPDATE presets SET folder = ?2 WHERE id = ?1",
            params![id, folder.trim()],
        )?;
        self.preset(id)
    }

    /// Folder names in use, sorted.
    pub fn preset_folders(&self) -> Result<Vec<String>> {
        Ok(self
            .conn
            .prepare("SELECT DISTINCT folder FROM presets WHERE folder != '' ORDER BY folder COLLATE NOCASE")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?)
    }

    /// Rename a preset, change its groups, and optionally replace its values (e.g. with the current
    /// photo's settings).
    pub fn update_preset(
        &mut self,
        id: i64,
        name: &str,
        groups: &[Group],
        settings: Option<&Settings>,
    ) -> Result<Preset> {
        let old = self.preset(id)?;
        let name = name.trim();
        if name.is_empty() || groups.is_empty() {
            return Err(invalid("a preset needs a name and at least one group"));
        }
        if self.preset_name_taken(name, Some(id))? {
            return Err(invalid(format!(
                "there is already a preset called \"{name}\""
            )));
        }
        let settings = settings.unwrap_or(&old.settings);
        let groups_json = serde_json::to_string(groups).map_err(|e| invalid(e.to_string()))?;
        self.conn.execute(
            "UPDATE presets SET name = ?2, groups = ?3, settings = ?4 WHERE id = ?1",
            params![id, name, groups_json, canonical_json(settings)],
        )?;
        self.preset(id)
    }

    /// Copy a preset as "<name> copy" (numbered if taken).
    pub fn duplicate_preset(&mut self, id: i64) -> Result<Preset> {
        let p = self.preset(id)?;
        let name = self.free_preset_name(&format!("{} copy", p.name))?;
        self.insert_preset(&name, &p.folder, &p.groups, &p.settings)
    }

    /// What applying `preset_id` at `amount` would make of the photo's settings, without applying it.
    pub fn preview_preset(&self, image_id: i64, preset_id: i64, amount: f32) -> Result<Settings> {
        let p = self.preset(preset_id)?;
        let mut s = self.develop_settings(image_id)?;
        pe_develop::blend(&mut s, &p.settings, &p.groups, amount);
        Ok(s)
    }

    /// A preset as `.pepreset` file text.
    pub fn export_preset(&self, id: i64) -> Result<String> {
        let p = self.preset(id)?;
        let v = serde_json::json!({
            "format": FORMAT,
            "version": VERSION,
            "name": p.name,
            "folder": p.folder,
            "groups": p.groups,
            "settings": partial_json(&p.settings, &p.groups),
        });
        Ok(serde_json::to_string_pretty(&v).expect("json") + "\n")
    }

    /// Import a preset file (ours or an Adobe-style XMP); `file_name` names it when the file does not.
    /// A name already in use gets a number.
    pub fn import_preset(&mut self, text: &str, file_name: &str) -> Result<ImportedPreset> {
        let fallback = std::path::Path::new(file_name)
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Imported".into());
        let (name, folder, groups, settings, report) = match PresetFile::detect(file_name, text) {
            PresetFile::Ours => {
                let (n, g, s) = parse_ours(text)?;
                let folder = serde_json::from_str::<serde_json::Value>(text)
                    .ok()
                    .and_then(|v| v.get("folder")?.as_str().map(str::to_string))
                    .unwrap_or_default();
                (n.unwrap_or(fallback), folder, g, s, XmpReport::default())
            }
            PresetFile::Xmp => {
                let x = parse_xmp(text)?;
                let m = map_xmp(&x);
                if m.groups.is_empty() {
                    return Err(invalid("the XMP file has no settings this app can use"));
                }
                let folder = x.group.clone().unwrap_or_default();
                (
                    x.name.unwrap_or(fallback),
                    folder,
                    m.groups,
                    m.settings,
                    m.report,
                )
            }
        };
        let name = self.free_preset_name(&name)?;
        let preset = self.insert_preset(&name, &folder, &groups, &settings)?;
        let applied = preset
            .groups
            .iter()
            .map(|g| g.label().to_string())
            .collect();
        Ok(ImportedPreset {
            preset,
            applied,
            approximated: report.approximated,
            left_out: report.left_out,
            unmapped: report.unmapped,
        })
    }
}

/// Parse our own preset file: (name, groups, settings over defaults).
pub fn parse_ours(text: &str) -> Result<(Option<String>, Vec<Group>, Settings)> {
    let v: serde_json::Value =
        serde_json::from_str(text).map_err(|e| invalid(format!("not a preset file: {e}")))?;
    if v.get("format").and_then(|f| f.as_str()) != Some(FORMAT) {
        return Err(invalid("not a photo-editor preset file"));
    }
    let version = v.get("version").and_then(|n| n.as_u64()).unwrap_or(0);
    if version == 0 || version > VERSION as u64 {
        return Err(invalid(format!(
            "preset file version {version} is not supported (this app reads version {VERSION})"
        )));
    }
    let groups: Vec<Group> = serde_json::from_value(v.get("groups").cloned().unwrap_or_default())
        .map_err(|e| invalid(format!("bad groups: {e}")))?;
    let mut full = serde_json::to_value(Settings::default()).expect("json");
    if let (Some(obj), Some(part)) = (
        full.as_object_mut(),
        v.get("settings").and_then(|s| s.as_object()),
    ) {
        for (k, val) in part {
            if obj.contains_key(k) {
                obj.insert(k.clone(), val.clone());
            }
        }
    }
    let settings: Settings =
        serde_json::from_value(full).map_err(|e| invalid(format!("bad settings: {e}")))?;
    let name = v
        .get("name")
        .and_then(|n| n.as_str())
        .map(str::to_string)
        .filter(|n| !n.trim().is_empty());
    Ok((name, groups, settings.clamped()))
}

// --- Adobe-style XMP presets ---------------------------------------------------------------------

/// The `crs:` values of an XMP preset.
#[derive(Debug, Clone, Default)]
pub struct XmpPreset {
    pub name: Option<String>,
    /// The preset's group (shown as a folder).
    pub group: Option<String>,
    /// Simple values by name (without the prefix), as written.
    pub values: Vec<(String, String)>,
    /// Point curves by name (`ToneCurvePV2012`, `...Red`, `...Green`, `...Blue`), points as written
    /// ("x, y", 0..255).
    pub curves: Vec<(String, Vec<String>)>,
    /// Other list-valued entries (reported as unmapped).
    pub lists: Vec<String>,
    /// Name of the creative profile ("look") the preset embeds, if any.
    pub look: Option<String>,
}

/// The point-curve entries we read.
const CURVE_KEYS: [&str; 4] = [
    "ToneCurvePV2012",
    "ToneCurvePV2012Red",
    "ToneCurvePV2012Green",
    "ToneCurvePV2012Blue",
];

impl XmpPreset {
    fn get(&self, key: &str) -> Option<&str> {
        self.values
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
    }
    fn num(&self, key: &str) -> Option<f32> {
        self.get(key)?.trim().trim_start_matches('+').parse().ok()
    }
    fn curve(&self, key: &str) -> Option<&[String]> {
        self.curves
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_slice())
    }
}

/// Read the `crs:` values (attributes and child elements) of an XMP document.
pub fn parse_xmp(text: &str) -> Result<XmpPreset> {
    use quick_xml::events::Event;
    let mut r = quick_xml::Reader::from_str(text);
    let mut x = XmpPreset::default();
    // The crs element we are inside (child-element form), and whether inside its rdf:li.
    let mut current: Option<String> = None;
    let mut in_li = false;
    let mut saw_xmp = false;
    // Depth inside a `crs:Look` element: its contents describe the profile, not the preset's own
    // settings, so only its name is kept.
    let mut look_depth = 0usize;
    loop {
        let event = r.read_event();
        if look_depth > 0 {
            match &event {
                Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                    if x.look.is_none() {
                        x.look = crs_attr(e, "Name");
                    }
                    if matches!(event, Ok(Event::Start(_))) {
                        look_depth += 1;
                    }
                }
                Ok(Event::End(_)) => look_depth -= 1,
                Ok(Event::Eof) => break,
                Err(e) => return Err(invalid(format!("not a valid XMP file: {e}"))),
                _ => {}
            }
            continue;
        }
        match event {
            Ok(Event::Eof) => break,
            Err(e) => return Err(invalid(format!("not a valid XMP file: {e}"))),
            Ok(Event::Start(ref e)) | Ok(Event::Empty(ref e))
                if e.name().as_ref() == b"crs:Look" =>
            {
                x.look = crs_attr(e, "Name");
                if matches!(event, Ok(Event::Start(_))) {
                    look_depth = 1;
                }
            }
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                let name = String::from_utf8_lossy(e.name().as_ref()).into_owned();
                if name == "rdf:Description" || name == "x:xmpmeta" || name == "rdf:RDF" {
                    saw_xmp = true;
                }
                for a in e.attributes().flatten() {
                    let k = String::from_utf8_lossy(a.key.as_ref()).into_owned();
                    if let Some(k) = k.strip_prefix("crs:") {
                        let v = a
                            .unescape_value()
                            .map(|v| v.into_owned())
                            .unwrap_or_default();
                        x.values.push((k.to_string(), v));
                    }
                }
                if let Some(k) = name.strip_prefix("crs:") {
                    current = Some(k.to_string());
                } else if name == "rdf:li" {
                    in_li = true;
                }
            }
            Ok(Event::Text(t)) => {
                let v = t
                    .unescape()
                    .map(|v| v.trim().to_string())
                    .unwrap_or_default();
                if v.is_empty() {
                    continue;
                }
                match (&current, in_li) {
                    (Some(k), true) if k == "Name" => x.name = Some(v),
                    (Some(k), true) if k == "Group" => x.group = Some(v),
                    (Some(k), true) if CURVE_KEYS.contains(&k.as_str()) => {
                        match x.curves.iter_mut().find(|(n, _)| n == k) {
                            Some((_, pts)) => pts.push(v),
                            None => x.curves.push((k.clone(), vec![v])),
                        }
                    }
                    (Some(k), true) => {
                        if !x.lists.contains(k) {
                            x.lists.push(k.clone());
                        }
                    }
                    (Some(k), false) => x.values.push((k.clone(), v)),
                    _ => {}
                }
            }
            Ok(Event::End(e)) => {
                let name = String::from_utf8_lossy(e.name().as_ref()).into_owned();
                if name == "rdf:li" {
                    in_li = false;
                } else if name.starts_with("crs:") {
                    current = None;
                }
            }
            _ => {}
        }
    }
    if !saw_xmp {
        return Err(invalid("not an XMP file"));
    }
    if x.name.is_none() {
        x.name = x.get("Name").map(str::to_string);
    }
    if x.group.is_none() {
        x.group = x.get("Group").map(str::to_string);
    }
    x.group = x.group.filter(|g| !g.trim().is_empty());
    x.look = x.look.filter(|n| !n.trim().is_empty());
    Ok(x)
}

/// A `crs:` attribute of an element, unescaped.
fn crs_attr(e: &quick_xml::events::BytesStart, key: &str) -> Option<String> {
    e.attributes().flatten().find_map(|a| {
        (a.key.as_ref().strip_prefix(b"crs:") == Some(key.as_bytes()))
            .then(|| a.unescape_value().ok().map(|v| v.into_owned()))
            .flatten()
    })
}

/// Descriptive / bookkeeping `crs:` entries (never "unmapped").
const XMP_META: &[&str] = &[
    "Version",
    "ProcessVersion",
    "PresetType",
    "UUID",
    "SupportsAmount",
    "SupportsAmount2",
    "SupportsColor",
    "SupportsMonochrome",
    "SupportsHighDynamicRange",
    "SupportsNormalDynamicRange",
    "SupportsSceneReferred",
    "SupportsOutputReferred",
    "RequiresRGBTables",
    "CameraModelRestriction",
    "Copyright",
    "ContactInfo",
    "Name",
    "ShortName",
    "SortName",
    "Group",
    "Description",
    "HasSettings",
    "Cluster",
    "HasCrop",
    "AlreadyApplied",
    "ToneCurveName2012",
    "ToneCurveName",
    "CompatibleVersion",
    "CameraProfileDigest",
    "OverrideLookVignette",
    "GrainSeed",
    "AsShotTemperature",
    "AsShotTint",
    "LensProfileSetup",
];

/// Entries whose value here means "the usual behaviour", which ours already is: the vignette that
/// spares highlights (style 1) and the middle colour-noise detail and smoothness.
const XMP_USUAL: &[(&str, &str)] = &[
    ("PostCropVignetteStyle", "1"),
    ("ColorNoiseReductionDetail", "50"),
    ("ColorNoiseReductionSmoothness", "50"),
];

/// Entries that only matter when another entry is non-zero: (entry prefix, the entry it depends on).
const XMP_DEPENDS: &[(&str, &str)] = &[
    ("DefringePurpleHue", "DefringePurpleAmount"),
    ("DefringeGreenHue", "DefringeGreenAmount"),
    ("PostCropVignette", "PostCropVignetteAmount"),
    ("GrainSize", "GrainAmount"),
    ("GrainFrequency", "GrainAmount"),
];

/// Profiles that describe a neutral, general-purpose rendering, which our built-in rendering stands
/// in for. Anything else is a creative profile and is reported.
const STANDARD_PROFILES: &[&str] = &[
    "Adobe Standard",
    "Adobe Color",
    "Adobe Monochrome",
    "Adobe Standard B&W",
    "Embedded",
];

fn is_standard_profile(name: &str) -> bool {
    let n = name.trim();
    n.is_empty() || STANDARD_PROFILES.iter().any(|p| p.eq_ignore_ascii_case(n))
}

/// Plain-language name for an entry with no counterpart here.
fn friendly(key: &str) -> String {
    let starts = |p: &str| key.starts_with(p);
    let label = if key == "AutoLateralCA" {
        "Automatic fringe removal"
    } else if starts("Defringe") {
        "Defringe"
    } else if starts("Lens")
        || key == "AutoLateralCA"
        || key == "VignetteAmount"
        || key == "VignetteMidpoint"
    {
        "Lens corrections"
    } else if starts("Perspective") || starts("Upright") {
        "Transform"
    } else if starts("Crop") || key == "HasCrop" {
        "Crop"
    } else if key == "PostCropVignetteStyle" {
        "Vignette style"
    } else if starts("ColorNoiseReduction") || starts("LuminanceNoiseReduction") {
        "Noise reduction detail"
    } else if starts("GrainSize") {
        "Grain size"
    } else if starts("Retouch") || starts("Spot") {
        "Spot removal"
    } else if starts("Mask")
        || starts("Gradient")
        || starts("CircularGradient")
        || starts("PaintBased")
        || key == "Corrections"
    {
        "Local adjustments"
    } else if key == "ToneCurve" || key.ends_with("2010") || key.ends_with("2012Legacy") {
        "Settings from an older process version"
    } else if starts("Auto") {
        "Auto settings"
    } else {
        return key.to_string();
    };
    label.to_string()
}

/// What an import could not carry over exactly.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct XmpReport {
    /// Plain-language names of settings carried over onto a different control.
    pub approximated: Vec<String>,
    /// Plain-language names of settings left out.
    pub left_out: Vec<String>,
    /// Raw `crs:` names left out.
    pub unmapped: Vec<String>,
}

/// The result of mapping an XMP preset onto our settings.
#[derive(Debug, Clone)]
pub struct XmpMapping {
    /// Our settings (over defaults).
    pub settings: Settings,
    /// The groups the preset sets.
    pub groups: Vec<Group>,
    pub report: XmpReport,
}

/// Parse "x, y" curve points; `None` for an identity curve.
fn curve_points(raw: &[String]) -> Option<Vec<[f32; 2]>> {
    let pts: Vec<[f32; 2]> = raw
        .iter()
        .filter_map(|p| {
            let mut it = p.split(',').map(|v| v.trim().parse::<f32>().ok());
            Some([it.next()??, it.next()??])
        })
        .collect();
    let identity = pts.iter().all(|p| (p[0] - p[1]).abs() < 0.5);
    (!identity && pts.len() >= 2).then_some(pts)
}

const BANDS: [&str; HUE_BANDS] = [
    "Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta",
];

/// Map an XMP preset onto our settings (over defaults), reporting what could not be carried over.
pub fn map_xmp(x: &XmpPreset) -> XmpMapping {
    let mut s = Settings::default();
    let mut approximated: Vec<String> = Vec::new();
    let mut left_out: Vec<String> = Vec::new();
    let mut groups: Vec<Group> = Vec::new();
    let mut used: Vec<String> = Vec::new();
    let take = |key: &str, used: &mut Vec<String>| -> Option<f32> {
        let v = x.num(key)?;
        used.push(key.to_string());
        Some(v)
    };
    let add = |g: Group, groups: &mut Vec<Group>| {
        if !groups.contains(&g) {
            groups.push(g);
        }
    };
    // Tone.
    for (key, group, field) in [
        ("Exposure2012", Group::Exposure, &mut s.exposure),
        ("Contrast2012", Group::Contrast, &mut s.contrast),
        ("Highlights2012", Group::Highlights, &mut s.highlights),
        ("Shadows2012", Group::Shadows, &mut s.shadows),
        ("Whites2012", Group::Whites, &mut s.whites),
        ("Blacks2012", Group::Blacks, &mut s.blacks),
        ("Texture", Group::Presence, &mut s.texture),
        ("Clarity2012", Group::Presence, &mut s.clarity),
        ("Dehaze", Group::Presence, &mut s.dehaze),
        ("Vibrance", Group::Color, &mut s.vibrance),
        ("Saturation", Group::Color, &mut s.saturation),
    ] {
        if let Some(v) = take(key, &mut used) {
            *field = v;
            add(group, &mut groups);
        }
    }
    // Colour mixer.
    for (b, band) in BANDS.iter().enumerate() {
        for (prefix, arr) in [
            ("HueAdjustment", &mut s.hsl.hue),
            ("SaturationAdjustment", &mut s.hsl.saturation),
            ("LuminanceAdjustment", &mut s.hsl.luminance),
        ] {
            if let Some(v) = take(&format!("{prefix}{band}"), &mut used) {
                arr[b] = v;
                add(Group::ColorMixer, &mut groups);
            }
        }
    }
    // Black and white.
    if let Some(v) = x.get("ConvertToGrayscale") {
        used.push("ConvertToGrayscale".into());
        s.treatment = if v.eq_ignore_ascii_case("true") {
            Treatment::Monochrome
        } else {
            Treatment::Color
        };
        add(Group::BlackWhite, &mut groups);
    }
    for (b, band) in BANDS.iter().enumerate() {
        if let Some(v) = take(&format!("GrayMixer{band}"), &mut used) {
            s.bw_mix[b] = v;
            add(Group::BlackWhite, &mut groups);
        }
    }
    // Colour grading.
    for (prefix, wheel) in [
        ("Shadow", &mut s.grading.shadows),
        ("Midtone", &mut s.grading.midtones),
        ("Highlight", &mut s.grading.highlights),
        ("Global", &mut s.grading.global),
    ] {
        let w = wheel;
        for (suffix, f) in [
            ("Hue", &mut w.hue),
            ("Sat", &mut w.saturation),
            ("Lum", &mut w.luminance),
        ] {
            if let Some(v) = take(&format!("ColorGrade{prefix}{suffix}"), &mut used) {
                *f = v;
                add(Group::ColorGrading, &mut groups);
            }
        }
    }
    if let Some(v) = take("ColorGradeBlending", &mut used) {
        s.grading.blending = v;
        add(Group::ColorGrading, &mut groups);
    }
    if let Some(v) = take("ColorGradeBalance", &mut used) {
        s.grading.balance = v;
        add(Group::ColorGrading, &mut groups);
    }
    // Split toning (the older two-tone control) lands on the shadow and highlight grading wheels,
    // with the widest blending so each tint reaches across the range. Explicit grading values win.
    let split_keys = [
        "SplitToningShadowHue",
        "SplitToningShadowSaturation",
        "SplitToningHighlightHue",
        "SplitToningHighlightSaturation",
        "SplitToningBalance",
    ];
    let num0 = |k: &str| x.num(k).unwrap_or(0.0);
    let graded = ["ColorGradeShadowSat", "ColorGradeHighlightSat"]
        .iter()
        .any(|k| num0(k) != 0.0);
    let split = [
        "SplitToningShadowSaturation",
        "SplitToningHighlightSaturation",
    ]
    .iter()
    .any(|k| num0(k) != 0.0);
    if split && !graded {
        s.grading.shadows.hue = num0("SplitToningShadowHue");
        s.grading.shadows.saturation = num0("SplitToningShadowSaturation");
        s.grading.highlights.hue = num0("SplitToningHighlightHue");
        s.grading.highlights.saturation = num0("SplitToningHighlightSaturation");
        s.grading.balance = num0("SplitToningBalance");
        s.grading.blending = 100.0;
        approximated.push("Split toning (as Color Grading)".into());
        add(Group::ColorGrading, &mut groups);
    }
    used.extend(split_keys.iter().map(|k| k.to_string()));
    // Region curve.
    let pc = &mut s.parametric;
    let mut region = false;
    for (key, f) in [
        ("ParametricShadows", &mut pc.shadows),
        ("ParametricDarks", &mut pc.darks),
        ("ParametricLights", &mut pc.lights),
        ("ParametricHighlights", &mut pc.highlights),
        ("ParametricShadowSplit", &mut pc.shadow_split),
        ("ParametricMidtoneSplit", &mut pc.midtone_split),
        ("ParametricHighlightSplit", &mut pc.highlight_split),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            region = true;
        }
    }
    // Point curves: 0..255 pairs, the same scale as ours; an identity curve means none.
    for (key, field) in CURVE_KEYS.iter().zip([
        &mut s.tone_curve,
        &mut s.tone_curve_red,
        &mut s.tone_curve_green,
        &mut s.tone_curve_blue,
    ]) {
        if let Some(raw) = x.curve(key) {
            used.push(key.to_string());
            region = true;
            if let Some(pts) = curve_points(raw) {
                *field = pts;
            }
        }
    }
    if region {
        add(Group::ToneCurve, &mut groups);
    }
    // Calibration.
    for (key, f) in [
        ("RedHue", &mut s.calibration.red_hue),
        ("RedSaturation", &mut s.calibration.red_saturation),
        ("GreenHue", &mut s.calibration.green_hue),
        ("GreenSaturation", &mut s.calibration.green_saturation),
        ("BlueHue", &mut s.calibration.blue_hue),
        ("BlueSaturation", &mut s.calibration.blue_saturation),
        ("ShadowTint", &mut s.calibration.shadow_tint),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            add(Group::Calibration, &mut groups);
        }
    }
    // Lens profile on/off (which profile is found from the photo's own lens).
    if let Some(v) = x.get("LensProfileEnable") {
        used.push("LensProfileEnable".into());
        s.lens.profile = if v.trim() == "1" || v.eq_ignore_ascii_case("true") {
            ProfileMode::On
        } else {
            ProfileMode::Off
        };
        add(Group::LensCorrections, &mut groups);
    }
    // Profile: a standard one is what our built-in rendering stands for; a creative one is reported.
    used.push("CameraProfile".into());
    for name in [x.get("CameraProfile"), x.look.as_deref()]
        .into_iter()
        .flatten()
    {
        if !is_standard_profile(name) {
            left_out.push(format!("Profile \u{201c}{}\u{201d}", name.trim()));
        }
    }
    // Detail.
    for (key, f) in [
        ("Sharpness", &mut s.sharpening.amount),
        ("SharpenRadius", &mut s.sharpening.radius),
        ("SharpenDetail", &mut s.sharpening.detail),
        ("SharpenEdgeMasking", &mut s.sharpening.masking),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            add(Group::Sharpening, &mut groups);
        }
    }
    for (key, f) in [
        ("LuminanceSmoothing", &mut s.noise_reduction.luminance),
        (
            "LuminanceNoiseReductionDetail",
            &mut s.noise_reduction.detail,
        ),
        ("ColorNoiseReduction", &mut s.noise_reduction.color),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            add(Group::NoiseReduction, &mut groups);
        }
    }
    // Effects.
    for (key, f) in [
        ("PostCropVignetteAmount", &mut s.vignette.amount),
        ("PostCropVignetteMidpoint", &mut s.vignette.midpoint),
        ("PostCropVignetteRoundness", &mut s.vignette.roundness),
        ("PostCropVignetteFeather", &mut s.vignette.feather),
        (
            "PostCropVignetteHighlightContrast",
            &mut s.vignette.highlights,
        ),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            add(Group::Vignette, &mut groups);
        }
    }
    for (key, f) in [
        ("GrainAmount", &mut s.grain.amount),
        ("GrainSize", &mut s.grain.size),
        ("GrainFrequency", &mut s.grain.roughness),
    ] {
        if let Some(v) = take(key, &mut used) {
            *f = v;
            add(Group::Grain, &mut groups);
        }
    }
    // White balance.
    if let Some(wb) = x.get("WhiteBalance") {
        used.push("WhiteBalance".into());
        let custom = || Some((x.num("Temperature")?, x.num("Tint").unwrap_or(0.0)));
        s.white_balance = match wb {
            "As Shot" => Some(WhiteBalance::AsShot),
            "Auto" => Some(WhiteBalance::Auto),
            _ => custom().map(|(temperature, tint)| WhiteBalance::Custom { temperature, tint }),
        }
        .unwrap_or_default();
        used.extend(["Temperature".into(), "Tint".into()]);
        add(Group::WhiteBalance, &mut groups);
    }
    // Everything else that would change a picture is reported.
    let neutral = |v: &str| {
        let t = v.trim().trim_start_matches('+');
        t.is_empty() || t.parse::<f64>().is_ok_and(|n| n == 0.0) || t.eq_ignore_ascii_case("false")
    };
    let mut unmapped: Vec<String> = x
        .values
        .iter()
        .filter(|(k, v)| {
            let usual = XMP_USUAL.iter().any(|(uk, uv)| uk == k && v.trim() == *uv);
            let inactive = XMP_DEPENDS.iter().any(|(prefix, on)| {
                k.starts_with(prefix) && k != on && neutral(x.get(on).unwrap_or("0"))
            });
            !used.contains(k)
                && !XMP_META.contains(&k.as_str())
                && !neutral(v)
                && !usual
                && !inactive
        })
        .map(|(k, _)| k.clone())
        .chain(
            x.lists
                .iter()
                .filter(|k| !XMP_META.contains(&k.as_str()))
                .cloned(),
        )
        .collect();
    unmapped.sort();
    unmapped.dedup();
    left_out.extend(unmapped.iter().map(|k| friendly(k)));
    let mut seen = std::collections::HashSet::new();
    left_out.retain(|l| seen.insert(l.clone()));
    groups.sort_by_key(|g| Group::ALL.iter().position(|a| a == g));
    XmpMapping {
        settings: s.clamped(),
        groups,
        report: XmpReport {
            approximated,
            left_out,
            unmapped,
        },
    }
}
