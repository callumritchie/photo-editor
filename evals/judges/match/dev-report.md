# Judge `match` on dev (54 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 33 | 1 |
| **Human Fail** | 3 | 17 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 97% (33/34, 95% CI 85–99%) | 85% (17/20, 95% CI 64–95%) |
| Real answers only | 100% (29/29) | 67% (4/6) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-022 — human Fail, judge Pass (false pass: too lenient)

- Item: make it more dramatic (d20)
- Your reason: Too subtle an edit
- Judge: Asked to make the photo more dramatic. AFTER is visibly darker overall (brightness -6.5, average difference 7.0). The background fabric and corners sink deeper into shadow, while the studded ball keeps its highlights and looks more contrasty, with a stronger light-to-dark separation. The metal rings and brass studs stand out more against the dark surroundings. The maroon fabric is richer and moodier. This is a clear, visible change in the direction of drama, not a subtle one. Nothing looks broken: there are no blown highlights, no haze or reversed vignette at the corners (they are darker), and detail on the ball is preserved. A slight cool shift is negligible and fits the mood.

### m-026 — human Fail, judge Pass (false pass: too lenient)

- Item: bring back the sky, it's blown out (d05)
- Your reason: Too sublte an edit
- Judge: Asked to bring back a blown-out sky. The BEFORE sky is not truly blown out: it already has blue and detailed clouds, with only the brightest cloud tops near white. AFTER is darker across the whole frame (brightness -10.7, average pixel difference 10.7), so this is a visible change. The sky is deeper blue and the clouds are slightly more defined, with the bright cloud on the left less white. The dunes, grass and sea are also noticeably darker, so the edit is a global darkening rather than a sky-specific recovery. The shadows in the foreground are heavier and some detail is lost there. Still, the direction is right: highlight and sky brightness are reduced and cloud detail is better. The change is clearly visible and no haze, clipping or colour cast was introduced. The foreground darkening is a mild side effect but not broken, so the edit does what the person would expect.

### m-064 — human Fail, judge Pass (false pass: too lenient)

- Item: make it pop (d03)
- Your reason: –
- Judge: Asked to make the photo pop, meaning more punch, contrast and colour. AFTER has a measured average difference of 9.4, so a visible change did happen. It is mostly darker (brightness -7.8) with somewhat more contrast: the grass is a bit deeper green and the tree trunks and the dark pine foliage look heavier. The sandstone wall on the left is a bit richer. The sky is a little more saturated at the top, and the scene has more depth than BEFORE, which looked flat and hazy. The darkening is moderate and does not crush the shadows, and there is no clipping or edge haze. The result reads as more punchy and defined, which is what 'pop' asks for.

### m-065 — human Pass, judge Fail (false fail: too strict)

- Item: more vibrant → too much, pull it back (d17)
- Your reason: –
- Judge: Asked for more vibrant, then told it was too much and to pull it back. The result should be a moderate boost in colour over the original. Comparing BEFORE and AFTER, the AFTER greens look slightly richer and a little warmer and yellower, with the blue boat and pink blossoms looking marginally more saturated. The measured difference is 4.1 with warmth +3.1 and brightness -1.6. This is a visible shift, but the main change I can point to is a warm, yellow-green cast, and the overall vibrancy lift is subtle and hard to distinguish from the original. Side by side, the photo does not clearly read as more vibrant; it looks mostly the same, with a slight warm tint. Given the pulled-back request, a modest boost is acceptable, but this is too faint to point to clearly.

