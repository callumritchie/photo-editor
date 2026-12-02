# UX/UI audit — baseline (Nov 2026)

Screens were captured with the app's self-snapshot mode against scratch catalogs, never a real library. They are in `baseline/`:
`01-grid`, `02-empty`, `03-single-develop`, `04-develop-sections`, `05-masks`, `06-crop`, `07-keywords`.
The worst-case data set (`08`–`10`) adds:
- an 85-character filename and a Japanese+emoji filename;
- an 8-level keyword path, plus Cyrillic, CJK, emoji and 1-character keywords;
- long and emoji collection names;
- an extra version, a stack, and every rating/flag/label combination.

Lenses: break-ui (worst-case data), apple-design (hierarchy, wayfinding, feedback, materials, typography) and emil-design-eng (control feel).
Mobbin reference research is still to do (it needs the MCP connected).

## Overall diagnosis
The app is **stock SwiftUI in light mode**. Every surface uses system greys (`windowBackgroundColor`, `controlBackgroundColor`). Type is `.headline`/`.caption`, controls are default `Slider`/`Picker`/`DisclosureGroup`, and the only colour is system blue. Two consequences:
1. **It looks generic.** Nothing about it says "photo tool", and there is no identity, name or icon.
2. **It works against the job.** Bright grey and white chrome around photos skews how people judge exposure and colour. Pro editors use a dark, neutral surround for this reason.

## Ranked findings
Severity: **H** breaks a task or misleads, **M** is friction, **L** is polish. Effort: S/M/L.

| # | Sev | Eff | Area | Finding | Fix direction |
|---|-----|-----|------|---------|---------------|
| 1 | H | M | Global | Light grey/white chrome around photos biases tonal judgement. Grid cells are white cards. | Dark neutral surround (canvas near 12–15% L, panels slightly lighter) and a forced dark appearance. |
| 2 | H | S | Grid | **Pick flag is invisible**: a white `flag.fill` on a white card (`Views.swift` ThumbCell). Image 1 and image 4 are both picked, and you can't tell. | Use a token-coloured flag badge on a solid chip. Picks get an accent tick and rejects a muted ✕, distinct from the red label. |
| 3 | H | M | Wayfinding | No visible Library ↔ Develop mode switch. Entering and leaving the single-photo view relies on hidden gestures and keys. The window title is always "Photo Editor", so it never says where you are. | A segmented mode switcher in the toolbar (Library / Develop). Title = current source (folder or collection) and count. A breadcrumb in the single-photo view. |
| 4 | H | S | Develop | Bipolar sliders (Exposure, Contrast, Tint…) fill from the left edge, so "+0" looks like 50% of something. | Custom slider: centre-zero fill for bipolar parameters, a gradient track for Temp/Tint/Hue, double-click to reset, a tick at the default. |
| 5 | M | S | Masks | Adding a mask leaves the **Masks section collapsed**, so the active tool's controls are off-screen (`05-masks`). The overlay is fully saturated red at full strength. | Auto-expand and scroll to the Masks section when a mask is selected. An overlay colour/opacity token with an accent-tinted default and an "overlay" toggle. |
| 6 | M | M | Develop | Low density: each slider row is about 80 pt, so only about 8 controls fit. There's no histogram. Section headers look the same as labels. | A compact row (label, value and track in about 36 pt), a histogram at the top of the inspector, and stronger section headers with a per-section reset. |
| 7 | M | S | Keywords | The inspector truncates the **leaf**: "Places > Europe > France…" hides the actual keyword. | Show the leaf first with the path dimmed (`Sacré-Cœur steps…  · Places › … › Montmartre`), middle-truncated, with the full path in a tooltip. |
| 8 | M | S | Keywords | Parent keywords show **0** while their children hold photos. A tag icon on every row adds noise in deep trees. | Show aggregate counts, or hide 0 on parents. Use the icon only at the root level, plus disclosure chevrons. |
| 9 | M | S | Grid | Unrated photos show "·····" placeholder dots: noise on every cell. No filename is visible anywhere, even on hover. | Hide the rating when it's 0 (show it on hover). An optional filename/metadata line with a density toggle. Middle-truncate long names. |
| 10 | M | S | Grid | Selection is a pale blue wash behind the whole cell. With multi-select it's hard to tell the primary (focused) photo from the rest. | A selection ring in accent. The focused photo gets a thicker ring, the others a thin one. A subtle hover lift. |
| 11 | M | S | Grid | The version and stack badges sit half outside the image at the cell's top-right, with inconsistent placement and styling. | One badge system: a bottom-left chip cluster inside the image, using the same chip component. |
| 12 | M | S | Toolbar | Toolbar crowding: a rating picker, filter menu, sort menu, size slider, keywords, import, export and search all have equal weight. The thumbnail-size slider takes prime space. | Group them: filters as one filter bar under the toolbar (rating stars, flag, label dots as toggles). Move size to a footer or ⌘+/−. Import/Export as primary actions. |
| 13 | M | S | Develop | The undo/redo/Reset/Settings row is unanchored. "Settings" in the system accent reads as the primary action. | An inspector header: a histogram, then history controls as quiet icon buttons, and Reset as a tertiary text button. |
| 14 | M | S | Crop | In crop mode the inspector still shows the full Develop panel, and the crop controls (aspect, angle) aren't prominent. | When cropping, swap the inspector to a crop tool panel (aspect presets, straighten, flip, Done). |
| 15 | L | S | Sidebar | Section headers are faint grey, there's no visual difference between Library, Collections, Keywords and Folders, and long names truncate without a tooltip. | Sidebar typography tokens, `.help()` with the full name, a tertiary count style. |
| 16 | L | S | Empty state | Generic SF Symbol, and "No Photos" in grey. | A branded empty state: logo mark, a one-line value statement, a primary "Import Photos" button and a drag-and-drop hint. |
| 17 | L | S | Status | Toasts and status pills use `.regularMaterial` with inconsistent paddings and positions (the status bar and export status overlap at the bottom). | One `Toast`/`StatusPill` component with fixed slots, and enter/exit motion. |
| 18 | L | M | Motion | No motion anywhere except system defaults: mode changes, section expand, selection and toasts all snap. | Motion tokens (critically damped springs, 0.25–0.35 s response). Respect Reduce Motion. Keep slider drags 1:1 with no animation. |
| 19 | L | S | Brand | No name, logo or app icon. The bundle shows the generic app icon. | Phase 2: name, mark, icon (`.icns`) and `CFBundleIconFile`. |

## Worst-case results (break-ui)
- **Long filename (85 characters)**: never visible in the grid, so it's unknown. The photo status bar would push the EXIF info off-screen. *Fix: middle-truncate the filename and keep EXIF at a fixed priority.*
- **Japanese + emoji filename**: renders correctly in the photo status bar ✓.
- **Long and emoji collection names**: tail-truncated with no tooltip, and the emoji renders as an icon next to the folder icon (a double icon). *Fix: tooltip, and treat a leading emoji as the row icon.*
- **8-level keyword path**: the sidebar indents about 24 pt per level and runs out of width by level 7. The inspector hides the leaf (finding 7). *Fix: 12 pt indent, chevrons, leaf-first display.*
- **Single-character keyword "x"**: fine ✓. **Cyrillic/CJK**: fine ✓.
- **Rejected + purple label**: the red ✕ for reject competes with the red colour label. *Fix: reject uses a neutral token (muted ✕ and a desaturated thumb), not red.*
- **Empty catalog**: works, but feels generic (finding 16).

## Backlog order (feeds Phase 4)
1. Dark theme tokens + forced appearance (1)
2. Thumb cell rework (2, 9, 10, 11)
3. Mode switcher + title/wayfinding (3)
4. `PESlider` (4) + compact inspector rows + histogram (6, 13)
5. Masks auto-expand + overlay token (5)
6. Keyword display fixes (7, 8)
7. Filter bar / toolbar regroup (12)
8. Crop inspector (14)
9. Sidebar, empty state, toasts (15–17)
10. Motion pass (18)

## Direction decision (2026-11-27)
After five direction boards and a four-variant live prototype (Booth, Floating, Monochrome, Hairline), **Floating** was chosen:
- glass inspector, sidebar and filmstrip dock over a flat neutral backdrop (`#161618`), never over the photo;
- pill controls, sentence-case sections and a safelight-amber accent;
- a solid fallback when Reduce Transparency is on.

Tokens are in `tokens.json`. The prototype's worst-case pass added three rules:
- middle-truncate file names;
- give the photo count its own slot in the title;
- fade the filmstrip's trailing edge.

## Status after the SwiftUI build (2026-11-29)
All 19 findings are addressed. The after snapshots are in `after/`. The component gallery runs with `PE_GALLERY=1`; add `PE_GALLERY_WORST=1` for worst-case data.

| # | Finding | Fix |
|---|---------|-----|
| 1 | Light chrome around photos | Dark scheme, flat neutral canvas `#161618` |
| 2 | Invisible pick flag | Solid FlagBadge; rejects are muted, never red |
| 3 | No mode switch, generic title | ModeSwitcher (G/D), WindowTitle with the source and a count slot |
| 4 | Sliders fill from the left | ParamSlider: fill from zero, gradient tracks, Option for fine control, keys, VoiceOver |
| 5 | Masks section collapsed | Auto-opens and scrolls on mask select; amber overlay |
| 6 | Low density, no histogram | 34 pt rows, off-main histogram with EXIF |
| 7 | Keyword leaf hidden | Leaf first, path on a second line truncated from the start |
| 8 | Parent keywords show 0 | Subtree counts (may double-count photos tagged twice in one subtree) |
| 9 | Rating dots and no filename | Stars hidden at 0 until hover; middle-truncated names |
| 10 | Selection unclear | Amber ring, 2 pt on the focused photo |
| 11 | Inconsistent badges | One PhotoBadge, bottom-left inside the photo |
| 12 | Toolbar crowding | Filter bar; compact fallback; thumbnail size moved to ⌘= / ⌘− |
| 13 | Unanchored history row | Quiet undo/redo, Settings menu, ghost Reset All |
| 14 | Crop shows the full panel | Crop tool panel |
| 15 | Sidebar polish | Tabular counts, tooltips, a leading emoji used as the icon, 232 pt |
| 16 | Generic empty state | Branded first run; "No photos match" for filtered-empty |
| 17 | Toasts | One Toast, single slot at the top centre |
| 18 | No motion | Motion pass (see commit ac5cb28); keyboard actions never animate |
| 19 | No brand | Fixtone name, Safelight mark, AppIcon.icns |

Also fixed:
- missing-file warnings in the grid and Develop;
- slider drag performance: median main-thread tick 16.5 → 8.3 ms. Measure it with `PE_PERF_DRAG`.

Fallbacks can be checked with the `PE_REDUCE_TRANSPARENCY` and `PE_INCREASE_CONTRAST` dev flags.
