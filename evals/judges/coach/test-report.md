# Judge `coach` on test (13 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 4 | 2 |
| **Human Fail** | 1 | 6 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 67% (4/6, 95% CI 30–90%) | 86% (6/7, 95% CI 49–97%) |
| Real answers only | 60% (3/5) | 0% (0/1) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### c-006 — human Pass, judge Fail (false fail: too strict)

- Item: The scene is dim, with a mean luma of 88/255, so it looks murky and heavy. (c02)
- Your reason: –
- Judge: Claims the scene is dim, murky and heavy. The photo shows a bathroom with a wall-mounted hair dryer, soap dispenser, mirror and counter. The walls are light cream and fairly bright, the countertop is a warm beige, and the chrome highlights are clear. Lighting is warm and a bit moody, but the exposure looks normal and the image is not murky or heavy. A mean luma of 88 is a normal value, and a viewer would not call this dim without being talked into it. The tone claim is overstated.

### c-011 — human Pass, judge Fail (false fail: too strict)

- Item: There is a warm lean of +12.5, so the grey patches look slightly off-neutral. (c01)
- Your reason: –
- Judge: Claims the photo has a warm lean so the grey patches look slightly off-neutral. The photo shows an X-Rite ColorChecker held in a hand, with grey/neutral patches visible. Looking at them, the greys in the top row look fairly neutral to slightly cool/bluish (the right-hand squares lean blue), and the bottom-row grey patches look neutral to slightly greenish. The background is dark and neutral to slightly greenish-olive. The skin of the hand looks warm, as expected for skin. There is no visible warm cast on the grey patches; if anything the image leans cool or neutral. The claim of a warm lean making greys look off-neutral does not match what is visible.

### c-025 — human Fail, judge Pass (false pass: too lenient)

- Item: There is a warm lean of +18, which dulls the blues; cool the white balance slightly. (c06)
- Your reason: –
- Judge: Claims the photo has a warm lean that dulls the blues. The image is a painted mural with strong oranges, yellows and reds, plus a warm brownish cast over the whole surface, so a warm lean is plausible. The blues (jacket, horse) are still fairly saturated and clearly visible, but they are slightly muted by the warm tint, so 'dulls the blues' is not clearly false. The warm lean holds, and the blues claim is mild and acceptable. The suggestion is not judged.

