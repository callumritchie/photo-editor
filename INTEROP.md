# Interoperability facts and their sources

This project reads (and may later write) files produced by other photo applications, such as catalogs, XMP sidecars and presets.
Every compatibility fact that the code relies on must be listed here **with a permitted source**. Nothing may be added that is known
only from decompiling or disassembling another program.

## Permitted sources

| Tag | Meaning |
|---|---|
| `[public-doc]` | Published by the format owner: specifications, SDK documentation, developer guides (e.g. Adobe XMP Specification, DNG Specification, Lightroom Classic SDK Guide). Cite the document and section. |
| `[data]` | Observed by inspecting the user's own data files (catalog databases, sidecars, preview caches, preference files) with ordinary tools (SQLite, hex viewer, text editor). Describe what was inspected; never commit the files themselves. |
| `[literature]` | Published papers, standards (ISO/IEC/CIE/EXIF/IPTC) or openly licensed projects' documentation. Cite the reference. |

## Rules

1. One row per fact the code depends on, added in the same change as the code.
2. Describe facts in our own words. Do not paste third-party code, SQL, schemas, presets or other copyrightable text.
3. If a fact can't be sourced as above, the code must not depend on it. Design our own behaviour instead.

## Facts

| Area | Fact | Source |
|---|---|---|
| XMP presets | A preset is an XMP document whose settings are attributes or child elements in the Camera Raw settings namespace (prefix `crs`). Its display name is a language alternative under `crs:Name`, and the group it is listed under is one under `crs:Group`. | `[data]` the user's own `.xmp` preset files, read in a text editor |
| XMP presets | Tone sliders use the `2012` names (`Exposure2012` in stops, `Contrast2012`, `Highlights2012` … on ±100); numbers may carry a leading `+`. | `[data]` as above |
| XMP presets | Point curves are ordered lists of `"x, y"` pairs on 0–255: `ToneCurvePV2012` for the master curve and `ToneCurvePV2012Red`, `…Green`, `…Blue` per channel. `0, 0` → `255, 255` means unchanged. | `[data]` as above |
| XMP presets | The region curve is `ParametricShadows`, `ParametricDarks`, `ParametricLights`, `ParametricHighlights` (±100) and `ParametricShadowSplit`, `ParametricMidtoneSplit`, `ParametricHighlightSplit` (percent; 25, 50, 75 when untouched). | `[data]` as above |
| XMP presets | Split toning is `SplitToningShadowHue`/`…Saturation`, `SplitToningHighlightHue`/`…Saturation` (hue in degrees, saturation 0–100) and `SplitToningBalance` (±100). Newer presets may also carry `ColorGrade…` values, which Fixtone prefers. | `[data]` as above |
| XMP presets | `CameraProfile` names the colour profile (e.g. "Adobe Standard"). A `crs:Look` element describes a creative profile: its name, plus its own settings, which are not the preset's settings. | `[data]` as above |
| XMP presets | Camera calibration (mapped onto Fixtone's own Calibration controls, ±100 each) is `RedHue`, `RedSaturation`, `GreenHue`, `GreenSaturation`, `BlueHue`, `BlueSaturation` and `ShadowTint` (0 = untouched). | `[data]` as above |
| XMP presets | Some entries only matter when another is non-zero: defringe hue ranges with their amount, vignette shape and style with `PostCropVignetteAmount`, grain size and roughness with `GrainAmount`. `PostCropVignetteStyle` 1 is the style written when untouched, and colour noise detail and smoothness rest at 50. | `[data]` as above |
| XMP presets | `LensProfileEnable` is 1 when the lens profile is on. | `[data]` as above |
