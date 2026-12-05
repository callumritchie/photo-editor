# Judge `pins` on test (20 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 13 | 1 |
| **Human Fail** | 1 | 5 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 93% (13/14, 95% CI 69–99%) | 83% (5/6, 95% CI 44–97%) |
| Real answers only | 100% (13/13) | 0% (0/1) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### p-020 — human Pass, judge Fail (false fail: too strict)

- Item: Colour patches and grey row are now readable. (d11)
- Your reason: –
- Judge: The note is about the colour patches and the grey row of the colour checker. The coloured squares run along the top strip and fill the lower card, and the grey row is the bottom row of patches on each card. The ring is in the upper card on a pale blue-white patch in the middle section, between the top colour strip and the dark grey strip. Those are the white-balance or tone reference chips, not the main colour patches and not the grey row. Because the ring is on a different set of patches than the ones named, it is not on the thing the note talks about.

### p-039 — human Fail, judge Pass (false pass: too lenient)

- Item: The sea picks up a cooler tone. (d16)
- Your reason: –
- Judge: The note is about the sea, which is the band of water on the left side of the photo, running along the beach beneath the horizon. The ring is at about (154, 169), on the dark blue water just below the horizon line. It sits on the sea, so it is on the thing named.

