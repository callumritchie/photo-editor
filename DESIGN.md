# Fixtone design rules

Read this before building or changing any UI in the Mac app. Every value named here lives in
`app/Sources/PhotoEditor/DesignSystem/Tokens.swift` (mirrored in `docs/design/tokens.json`).
`scripts/check-design-tokens.sh` flags raw colours and system text styles outside `DesignSystem/`.

## Color

- **Fixtone's interface is dark only.** Keep `.preferredColorScheme(.dark)` on the window. Never add a light theme or light chrome surfaces.
  Why: "i like the darker mode".
  <!-- 2026-11-27: "some combination of a b and D - i like the darker mode"; earlier picked "Dark pro + one accent" -->

- **One accent: safelight amber, `FX.C.accent` (`#ff8a2b`).** Use it only for selection, focus, the active mode and the single primary action in a view. No second brand hue in the interface.
  Why (inferred, accepted with "all"): Floating (amber) was kept over Monochrome (no accent) and Hairline (cyanotype blue).
  <!-- 2026-11-27: "keep floating"; 2026-11-29: approved via "all" -->

## Surfaces

- **The inspector, filmstrip and any future side panels are `.fxPanel()` glass over the flat `FX.C.canvas` (`#161618`).**
  - One level of glass only. Never put a panel inside a panel.
  - Never put glass behind the photo, and never use a blurred copy of the photo as a backdrop.
  - Pad the photo clear of every panel.

  Why: a blurred photo behind the panels tints colour judgement (from the prototype brief the user submitted).
  <!-- 2026-11-27: "keep floating" -->

## Motion

- **Keyboard actions never animate:** G/D mode keys, arrow navigation, rating, flag and label keys, filmstrip moves. Switching modes swaps the workspace instantly; only the ModeSwitcher thumb slides, and only on a click.
  Why: animating a tens-a-day or keyboard action reads as lag, and clicking and keys must behave the same (review findings, approved).
  <!-- 2026-11-29: "fix all" after review-animations blocked the mode-switch crossfade -->

- **Hover never moves or scales anything.** Hover feedback is colour, fill or cursor only. The slider track shows `NSCursor.resizeLeftRight`.
  Why: hover is a tens-a-day event; transforms at that frequency are decoration (review finding, approved).
  <!-- 2026-11-29: "fix all" -->

- **Motion values come only from `FX.M`, and every animation is gated on `accessibilityReduceMotion`.**
  - Press feedback scales to 0.97 at `FX.M.press` (160 ms).
  - Toasts enter at `FX.M.enter` (200 ms, a 12 pt rise plus fade) and exit faster (150 ms fade).

  Why: subtle press feedback, exits faster than entrances, and Reduce Motion respected (review findings, approved).
  <!-- 2026-11-29: "fix all" -->

## Copy

- **The product is called "Fixtone"**, in Title Case in copy and in `CFBundleName`. Never "FixTone", "FIXTONE", "fixtone", the old name "Fixer", or "Photo Editor".
  Why: the user renamed the app; "Fixposure", the first pick, is already a retouching business.
  <!-- 2026-11-27: picked "Fixer" from Emulsion / Argent / Albumen / Fixer. 2026-12-01: renamed "Fixtone" -->

## Brand

- **The mark is the Safelight (R2): lit amber above the line, a three-step tone ramp below. Draw it with `BrandMark`; below 24 pt it switches to the small form (lit over latent grey).** The wordmark (L1) is "Fixt", the small mark as the o, "ne". Rules, clear space and the reveal are in [docs/design/brand/BRAND.md](docs/design/brand/BRAND.md).
  Why: the user picked Direction A, mark R2 and logotype L1 from the brand artifact.
  <!-- 2026-12-01: "yes, r2. l1, direction A" -->
- **Brand motion happens once: the develop-in on the empty library.** The mark never animates anywhere else, including launch and mode switches.
  Why: first-run is the only delight budget; everything else is used too often to animate.
  <!-- 2026-12-01: plan approved -->

## On-photo tools

- **Your hand drives a targeted drag, so it never animates.** It engages after 3 pt of vertical travel and then tracks 1:1 at 0.5 units per pt (a quarter with ⌥), with no acceleration and no momentum. Values accumulate per event and clamp at each step, so reversing at a limit responds at once and pressing ⌥ mid-drag never makes the value jump. The cursor is hidden and held where you pressed for the whole drag.
  Why: a value scrubber must give the same result for the same hand movement (gestures and apple-design review, approved).
  <!-- 2026-11-29: "yes" to building with the ask-emil answer -->

- **Esc mid-drag snaps back to the mouse-down values instantly and makes no history step.** A second Esc puts the tool away. Each gesture is exactly one history step, named by the core.
  Why: cancel must be trustworthy and cheap; a tween would trigger a string of renders.
  <!-- 2026-11-29 -->

- **Nothing glassy sits on the photo.** The HUD and the white-balance magnifier are solid `surface4` floats. The readout lives in the inspector, under the pinned histogram, not over the photo.
  Why: the Floating rule that glass never covers the image, and colour judgement stays honest.
  <!-- 2026-11-29: "this is good" on the on-photo tools prototype -->

- **The HUD appears instantly on the press and leaves with a 100 ms fade (`FX.M.hudExit`).** It is pinned to the press point, never to the moving cursor, and it flips side near the edges.
  Why: feedback belongs on the press; a chip whose position and numbers both change is hard to read.
  <!-- 2026-11-29 -->

- **The active tool gets `accentSubtle` and an amber glyph, never a solid accent fill.** W, T and J switch tools without animation, and picking a tool opens and scrolls to its inspector section instantly.
  Why: the Develop mode pill already holds the view's one filled accent; keyboard actions never animate.
  <!-- 2026-11-29 -->

- **Clipping uses `clip-high` (#FF3B6B) and `clip-shadow` (#3D7BFF), on the photo only.** They are data colours, not interface colours, and differ in lightness as well as hue. The overlay is a toggle, so it appears and disappears instantly.
  Why: the one-accent rule covers the interface, not data drawn on the image.
  <!-- 2026-11-29 -->

- **The tone curve shows one channel at a time: RGB, Red, Green or Blue tabs, with a • on any edited channel.** The curve and its points take `curve-red`, `curve-green` or `curve-blue` (data colours, like clipping), and RGB stays neutral. The targeted tool always works on RGB, so the tabs lock to RGB while it is on. The Regions sliders (Shadows, Darks, Lights, Highlights and three splits) sit under the curve, and the section's reset and edited dot cover every curve.
  Why: an imported preset must be visible and adjustable in the controls, not only on the photo.
  <!-- 2026-11-29: "an applied preset should be reflected in the curves, sliders etc for further fine tuning" -->

- **A preset you just applied is not previewed again until the pointer leaves its row, and the applied preset is marked in amber with a ✓.**
  Why: re-hovering previewed it twice, so moving away looked as if the preset had been undone.
  <!-- 2026-11-29: "the applied preset is only visible when i hover the name of the preset?" -->

- **Preset folders open and close with a chevron row (folder glyph, name, count) and never animate; the folder holding the applied preset is always open.** Folders come first, then presets in no folder. Menus elsewhere (grid Apply Preset, import sheet) show folders as submenus or sections.
  Why: 20+ imported presets made a flat list long; keeping the applied one visible keeps the ✓ in view.
  <!-- 2026-11-29: "keep going" after preset import work -->

- **Preset import reports in a sheet only when something was approximated, left out or failed; a clean import gets a toast.** Rows use plain words ("Defringe", "Split toning (as Color Grading)"), never XMP key names. The most serious rows come first (failed, then left out, then approximated), and the title counts failures.
  Why: the old alert listed raw `crs:` names, most of which had not been lost at all.
  <!-- 2026-11-29: screenshot of the "Presets Imported" alert -->

- **Values that change on every pointer move live in `OnPhotoState`, not on `DevelopModel`.** Only the overlay and the readout observe them.
  Why: publishing them on the model re-evaluated the whole inspector per mouse move and blew the 8.3 ms drag budget (clipping on: 135 late ticks before, about 10 after).
  <!-- 2026-11-29 -->

## Assist (AI suggestions)

- **AI suggestions appear on the sliders themselves, never in a separate list.** A suggested value is an amber ghost thumb on its slider, joined to the current thumb by a faint amber line. The proposed value sits in the value slot (`#FFB27A`), with a ✓ toggle at the end of the row. Sections with no suggestion drop to 45% opacity, and section headers count their suggestions. Changes with no slider in view (masks, colour mixer, crop) are listed under "Also changes" in a sticky bar at the bottom of the inspector, together with the count, the cost chip, Discard (esc) and Apply n (↩).
  Why: the user picked "On the sliders" over a command bar and a conversation thread. A suggestion is shown where you would make the change yourself, and the photo is never covered.
  <!-- 2026-11-30: "I like the on the sliders view best" (prototype https://claude.ai/artifact/2ZVtkzeDanVm3vJftSHBFM) -->

- **AI assist has its own inspector tab, beside Adjust; ⌘K switches to it and focuses the field.** The tab holds one conversation card (your requests as bubbles with a speech corner, Claude's replies beside the AI assist mark, Amount, a follow-up field that grows to four lines, and the footer "Not applied yet" with Discard and Apply) and, apart from it, "Worth trying next". Tabs switch instantly. Errors appear inline in the card, never as alerts. Suggestions stay on the sliders in Adjust as ghost thumbs.
  Why: the Assist area had melted into the histogram and sliders, and its Apply sat at the far bottom; a card in its own tab keeps the whole task in one place (board "Assist panel directions", refined B).
  <!-- 2026-12-02: "I like B - assist card best", then the refined-B comments; this replaces the 2026-11-30 rule "Ask is a pill field at the top of the inspector" -->

- **Pins on the photo are things worth trying next, never an explanation of the edit already made.** Each pin has a row in "Worth trying next", linked both ways (hover lights the other; click opens the note), and is not in the preview. Try sends it as the next request and builds on the unapplied draft, so one Apply commits everything as one step. Thumbs on replies and suggestions go to the local Assist log; a thumbs-down hides a suggestion with Undo and optional reasons. Show on photo (M) hides the pins, not the rows.
  Why: notes explaining a finished edit added little and felt disconnected from the panel; suggestions that aren't in the thread keep the conversation clean ("the chat and the recommendations should be separate").
  <!-- 2026-12-02: board comments; Try before Apply: "1 is better" (builds on the draft) -->

- **Every feature that proposes settings uses this one pattern:** describe an edit, edit coach, match across a set, learn my style, fitted presets and auto crop and perspective. Apply removes the ghosts, the thumbs tween into place in inspector order (stagger 0/30/55/75/90 ms, 220 ms `FX.M.easeOut`), and a toast with Undo fades in as the last one lands. Discard is instant.
  Why: one proposal state, learned once; the user sees the change, then chooses it.
  <!-- 2026-11-30 -->

- **The edit coach writes one line under the header of each section it affects, with an eye button that shows the evidence on the photo.** Its suggestions are ordinary slider proposals.
  Why: the user picked "In the sections" over a card under the histogram and numbered markers on the photo. The reason sits next to the change it explains, and nothing covers the photo.
  <!-- 2026-11-30: "in the sections, settings and pill look fine" -->

- **The analysis pill is a determinate ring with a count. It appears after 0.5 s of work and leaves 2 s after it finishes.** Settings › AI holds the Claude key, the model with its cost per request, the spend this month, a plain privacy statement and the on-device model downloads, each showing its licence and size.
  Why: status must be honest and must never flash. Cost and privacy stay visible.
  <!-- 2026-11-30 -->

- **When there's a choice, prefer the option that reuses an existing engine.** AI filters are rules, bursts become stacks, a depth mask uses the range-mask control, and AI output is validated by the same parsers as hand-made input.
  Why: the user delegated the open design choices: "go with the most reliable and scalable option".
  <!-- 2026-11-30 -->
