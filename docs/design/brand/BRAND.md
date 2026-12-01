# Fixtone brand

Fixtone joins the darkroom fixer, which makes a print permanent, with tone, which is most of what the app adjusts. The brand was chosen on 2026-12-01: Direction A ("Safelight"), mark R2, logotype L1. The working file is the Fixtone brand design-system artifact.

## Files

| File | Use |
|---|---|
| `fixtone-mark.svg` | The mark (R2), 24 px and up. |
| `fixtone-mark-small.svg` | The small form (R7) under 24 px, and the "o" of the wordmark. |
| `fixtone-wordmark-on-dark.svg`, `…-on-light.svg` | The wordmark (L1), as outlines. `scripts/readme-shots.sh` renders the README images from them. |
| `fixtone-app-icon.svg` | The app icon master. `scripts/make-icon.sh` turns it into `app/Resources/AppIcon.icns`. |

The wordmark letters are outlines of **Inter Display Bold** (Inter, by Rasmus Andersson, under the SIL Open Font License 1.1), taken at 42 px with Inter's own kerning and −0.04 em tracking. Inter was chosen over SF Pro because SF Pro's licence doesn't allow its outlines to be redistributed, and Inter Display is close to it in shape. To redraw the wordmark, outline the glyphs with CoreText (`CTFontCreatePathForGlyph`) from the static Inter Display Bold instance, then place the small mark centred in the o's advance at x-height.

## The mark

- **Geometry** (64-unit grid):
  - a disc of radius 27 centred at 32;
  - the lit half runs from the top to y 28.5. The line sits 1.5 above centre so the bright half doesn't look heavier;
  - the gap is 3.5;
  - the ramp starts at y 32, in three slices: x 0–22 `#3a3a40`, x 24–40 `#8e8e96`, x 42–64 `#c4c4ca`.
- **Small form:** the lit half runs to y 27, and the latent `#5a5a62` half starts at y 33.
- **Colours:** lit is `accent` `#ff8a2b` on dark and `accent-deep` `#b34a00` on light paper. In one ink, every part takes the ink, and the gaps carry the shape.
- **Clear space:** at least a quarter of the mark's height on every side.
- **Never:** put it on a photo, tint it with other colours, outline it, rotate it, add effects, or animate it outside the first-run reveal.

## The wordmark

- Inter Display Bold, outlined, tracking −0.04 em, Title Case: **Fixtone**. In the app's own text the name is set in the system font.
- The o is the small mark, set at x-height plus 5% overshoot and sitting on the baseline.
- Don't set the name in caps, and don't split the colour except through the o.

## Motion: develop-in

The mark plays its reveal once, on the first-run empty library. In animation terms it is a **stagger** of fade-ins: a cascade, shadows to highlights. The lit half arrives with the mark's own entrance. Then the three tone slices fade up shadows-first, at 80, 120 and 150 ms, each over 200 ms with the strong ease-out. It uses opacity only. With Reduce Motion on, the slices fade in together. It never plays at launch, on a mode switch, or after a keyboard action.

## Voice

- **Tagline:** "Fix the tone. Keep the original."
- Write plainly, specifically and calmly, as a printer in the darkroom would talk. Say what happened, then what to do next. No exclamation marks, no apologies, no emoji.
