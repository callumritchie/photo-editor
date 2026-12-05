# Judge `match` on test (23 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 13 | 4 |
| **Human Fail** | 1 | 5 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 76% (13/17, 95% CI 53–90%) | 83% (5/6, 95% CI 44–97%) |
| Real answers only | 80% (12/15) | 0% (0/1) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-051 — human Pass, judge Fail (false fail: too strict)

- Item: make the ball stand out more (s05)
- Your reason: –
- Judge: Asked to make the ball stand out more, with the ball selected in the amber box. Comparing BEFORE and AFTER, the ball is slightly crisper and a little brighter, with marginally more contrast in the washers and studs. The surrounding maroon fabric also looks a bit darker and less saturated, which adds a little separation. Both effects are very small. Side by side the two images look nearly the same, and I would have to hunt to find the difference. A request to make the ball stand out needs an obvious boost in brightness, contrast or separation from the background, and this does not provide one. Too subtle.

### m-054 — human Pass, judge Fail (false fail: too strict)

- Item: brighten the canoe (s07)
- Your reason: –
- Judge: Asked to brighten the canoe inside the amber box. Comparing the canoe in BEFORE and AFTER, the blue hull, wooden planks and rope look the same. The surrounding water and foliage also look unchanged. No whole-frame measurement was given, and I cannot point to a clear brightness lift in the selected area. A plain 'brighten' request should be obvious at a glance, so this is too subtle.

### m-061 — human Pass, judge Fail (false fail: too strict)

- Item: brighten the canoe (s07)
- Your reason: –
- Judge: Asked to brighten the canoe, selected by the amber box at the bottom centre. Comparing the canoe's blue hull, planks and the seat in BEFORE and AFTER, I cannot find a clear difference in brightness. The blue looks the same, and any lift is marginal at best. No measured change was given to confirm a shift, and the selection is small. A plain 'brighten' request should be obvious at a glance, so this is too subtle.

### m-064 — human Fail, judge Pass (false pass: too lenient)

- Item: make it pop (d03)
- Your reason: –
- Judge: Asked to make the photo pop, meaning more punch, contrast and colour. AFTER has a measured average difference of 9.4, so a visible change did happen. It is mostly darker (brightness -7.8) with somewhat more contrast: the grass is a bit deeper green and the tree trunks and the dark pine foliage look heavier. The sandstone wall on the left is a bit richer. The sky is a little more saturated at the top, and the scene has more depth than BEFORE, which looked flat and hazy. The darkening is moderate and does not crush the shadows, and there is no clipping or edge haze. The result reads as more punchy and defined, which is what 'pop' asks for.

### m-065 — human Pass, judge Fail (false fail: too strict)

- Item: more vibrant → too much, pull it back (d17)
- Your reason: –
- Judge: Asked for more vibrant, then told it was too much and to pull it back. The result should be a moderate boost in colour over the original. Comparing BEFORE and AFTER, the AFTER greens look slightly richer and a little warmer and yellower, with the blue boat and pink blossoms looking marginally more saturated. The measured difference is 4.1 with warmth +3.1 and brightness -1.6. This is a visible shift, but the main change I can point to is a warm, yellow-green cast, and the overall vibrancy lift is subtle and hard to distinguish from the original. Side by side, the photo does not clearly read as more vibrant; it looks mostly the same, with a slight warm tint. Given the pulled-back request, a modest boost is acceptable, but this is too faint to point to clearly.

