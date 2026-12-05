# Judge `match` on dev (22 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 12 | 1 |
| **Human Fail** | 1 | 8 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 92% (12/13, 95% CI 67–99%) | 89% (8/9, 95% CI 56–98%) |
| Real answers only | 91% (10/11) | 100% (4/4) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-016 — human Pass, judge Fail (false fail: too strict)

- Item: cooler → keep the skin tones natural (d19)
- Your reason: –
- Judge: Asked for a cooler photo, with a follow-up to keep skin tones natural (there are no people in the scene, so that adds nothing to check). The measured warmth drops by 10.0, so the frame did move cooler. Comparing the wall, it looks a bit less yellow and a bit more neutral than BEFORE. The worktop and baseboard still keep a strong orange-beige cast. The measured pixel difference of 3.9 is borderline. A plain 'cooler' request with no 'a touch' qualifier should be obvious at a glance, and here I have to look closely to see the shift. Nothing is harmed: there is no haze, clipping or cast on the edges. Overall the change goes the right way but is too subtle for the request.

### m-022 — human Fail, judge Pass (false pass: too lenient)

- Item: make it more dramatic (d20)
- Your reason: Too subtle an edit
- Judge: Asked to make the photo more dramatic. AFTER is clearly darker overall (brightness -6.5, average difference 7.0). The fabric around the sphere is deeper and more shadowed, the corners and edges fall off into near-black, and the sphere's highlights stand out with stronger contrast against the dark surroundings. The warmth shift is slight and cooler, which suits a moodier look. Detail on the sphere is kept and nothing is blown out. I see no haze or reversed vignette at the edges, and the edges are darker, which adds to the drama. The change is obvious side by side and goes the way the request implies.

