# Judge `coach` on dev (14 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 6 | 0 |
| **Human Fail** | 1 | 7 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 100% (6/6, 95% CI 61–100%) | 88% (7/8, 95% CI 53–98%) |
| Real answers only | 100% (5/5) | 50% (1/2) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### c-010 — human Fail, judge Pass (false pass: too lenient)

- Item: The studded metal ball would gain from more local contrast to make it stand out. (c05)
- Your reason: –
- Judge: Claims there is a studded metal ball and that it would gain from more local contrast to stand out, implying it does not stand out enough now. The photo does show a studded metal sphere with brass-coloured studs in rings, resting on dark maroon fabric. The ball is lit from above and is the sharp focal point against a dark, blurred background, but its lower half and edges sink into shadow and blend with the dark fabric. The surface detail is somewhat low in contrast, with muted tones and limited separation between the ball and its surroundings. A viewer would agree that the ball could use more local contrast to pop. The object is present and the implied claim is reasonable.

