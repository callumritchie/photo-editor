# Fixer design rules

Read this before building or changing any UI in the Mac app. Every value named here lives in
`app/Sources/PhotoEditor/DesignSystem/Tokens.swift` (mirrored in `docs/design/tokens.json`).
`scripts/check-design-tokens.sh` flags raw colours and system text styles outside `DesignSystem/`.

## Color

- **Fixer's interface is dark only.** Keep `.preferredColorScheme(.dark)` on the window. Never add a light theme or light chrome surfaces.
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

- **The product is called "Fixer"**, in Title Case in copy and in `CFBundleName`. Never "FIXER", "fixer" or "Photo Editor".
  Why: the user chose the name.
  <!-- 2026-11-27: picked "Fixer" from Emulsion / Argent / Albumen / Fixer -->
