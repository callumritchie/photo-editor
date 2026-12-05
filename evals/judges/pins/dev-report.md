# Judge `pins` on dev (22 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 14 | 1 |
| **Human Fail** | 1 | 6 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 93% (14/15, 95% CI 70–99%) | 86% (6/7, 95% CI 49–97%) |
| Real answers only | 93% (13/14) | 100% (1/1) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### p-002 — human Fail, judge Pass (false pass: too lenient)

- Item: The selected figures now sit at the centre of the frame. (s02)
- Your reason: –
- Judge: The note is about the selected figures, the terracotta animal sculptures sitting on the ledge. There are several of them: one at upper centre-left, two at the right and lower centre, and one at the bottom left. The ring is on the upper figure's body and foreleg, near its shoulder. That is one of the figures the note names, so the ring is on the thing named.

### p-046 — human Pass, judge Fail (false fail: too strict)

- Item: Grass picks up colour and contrast. (d03)
- Your reason: –
- Judge: The note is about the grass, which is the green-yellow lawn in the middle-left of the photo behind the bare trees. The ring sits at about (231, 384), at the lower edge of the lawn, right beside a tree trunk. The ground there looks dark, like bare soil or a shadowed path rather than grass. The grass is visible just above and to the left of the ring, and the dark patch seems to start right where the ring is. The ring is most likely on the dark bare ground, not on the grass, but it is very close to the grass edge. It is ambiguous, but the ring appears to be centred on the dark soil patch rather than on lawn.

