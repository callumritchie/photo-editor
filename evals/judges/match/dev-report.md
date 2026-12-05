# Judge `match` on dev (37 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 20 | 1 |
| **Human Fail** | 3 | 13 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 95% (20/21, 95% CI 77–99%) | 81% (13/16, 95% CI 57–93%) |
| Real answers only | 94% (17/18) | 71% (5/7) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-006 — human Fail, judge Pass (false pass: too lenient)

- Item: darken the sky (s06)
- Your reason: Too subtle
- Judge: Asked to darken the sky in the selected strip across the top (amber box). Comparing BEFORE and AFTER, the sky is somewhat deeper blue and the clouds look slightly more contrasty, especially at the top and the upper right. The white cumulus on the left is a bit less bright. The change is visible but modest. The dunes and grass below the box look unchanged, which is correct, and there is no clipping, haze or harm at the edges. The darkening is noticeable side by side and goes in the right direction, which is enough for a plain 'darken the sky'.

### m-019 — human Pass, judge Fail (false fail: too strict)

- Item: make this less orange (s08)
- Your reason: –
- Judge: Asked to make the selected area (the amber box over the mirror reflection at upper right) less orange. Comparing the mirror region in BEFORE and AFTER, the reflected wall and hair dryer look about the same, perhaps a hair less warm at most. The worktop and wall outside the box are unchanged, as expected for a selection. The change inside the box is not clearly visible side by side; I would have to hunt for it. Too subtle.

### m-022 — human Fail, judge Pass (false pass: too lenient)

- Item: make it more dramatic (d20)
- Your reason: Too subtle an edit
- Judge: Asked to make the photo more dramatic. AFTER is visibly darker overall (brightness -6.5, average difference 7.0). The background fabric and corners sink deeper into shadow, while the studded ball keeps its highlights and looks more contrasty, with a stronger light-to-dark separation. The metal rings and brass studs stand out more against the dark surroundings. The maroon fabric is richer and moodier. This is a clear, visible change in the direction of drama, not a subtle one. Nothing looks broken: there are no blown highlights, no haze or reversed vignette at the corners (they are darker), and detail on the ball is preserved. A slight cool shift is negligible and fits the mood.

### m-026 — human Fail, judge Pass (false pass: too lenient)

- Item: bring back the sky, it's blown out (d05)
- Your reason: Too sublte an edit
- Judge: Asked to bring back a blown-out sky. The BEFORE sky is not truly blown out: it already has blue and detailed clouds, with only the brightest cloud tops near white. AFTER is darker across the whole frame (brightness -10.7, average pixel difference 10.7), so this is a visible change. The sky is deeper blue and the clouds are slightly more defined, with the bright cloud on the left less white. The dunes, grass and sea are also noticeably darker, so the edit is a global darkening rather than a sky-specific recovery. The shadows in the foreground are heavier and some detail is lost there. Still, the direction is right: highlight and sky brightness are reduced and cloud detail is better. The change is clearly visible and no haze, clipping or colour cast was introduced. The foreground darkening is a mild side effect but not broken, so the edit does what the person would expect.

