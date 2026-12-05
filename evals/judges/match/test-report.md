# Judge `match` on test (17 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 5 | 4 |
| **Human Fail** | 1 | 7 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 56% (5/9, 95% CI 27–81%) | 88% (7/8, 95% CI 53–98%) |
| Real answers only | 50% (4/8) | 75% (3/4) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-001 — human Pass, judge Fail (false fail: too strict)

- Item: centre the crop on this (s02)
- Your reason: –
- Judge: Asked to centre the crop on the selected area (the amber box over the right-hand terracotta animal). The amber box spans roughly x 330-638 and y 163-487, so its centre is near (484, 325). The white crop box starts at about x 153 and y 102 and runs off the right and bottom edges of the frame, so it covers about x 153-768 and y 102-512, with its centre near (460, 307). That is close to the selected subject's centre, only about 24 px off horizontally and 18 px vertically. However, the crop is large and shifted only toward the top-left. It is not clearly a deliberate centring: the subject sits slightly right and below the crop centre, and the crop is clipped by the right and bottom image edges, so it cannot extend symmetrically around the subject. The measured pixel change is small, as expected for a crop. The result is roughly centred but loose. The crop is hugging the right and bottom edges, which looks like the crop was merely nudged rather than placed to centre the subject. The selected animal sits to the right-of-centre within the crop and reaches near the bottom edge. I judge this as not clearly satisfying the request.

### m-006 — human Fail, judge Pass (false pass: too lenient)

- Item: darken the sky (s06)
- Your reason: Too subtle
- Judge: Asked to darken the sky, with the amber box over the top strip of the image. In AFTER the sky inside the box is visibly deeper: the blue is richer and the clouds look a bit darker and more contrasty than in BEFORE. The measured whole-frame change is 4.1 and the brightness is -4.1. That is a large number for a change confined to a thin strip, so the sky change is clearly visible. The dunes, grass and sea below the box look unchanged. I see no blown areas, haze at the edges or colour cast, and the white cloud highlights still hold detail. The change goes the right way, is obvious side by side, and nothing else got worse.

### m-019 — human Pass, judge Fail (false fail: too strict)

- Item: make this less orange (s08)
- Your reason: –
- Judge: Asked to make the selected area (the amber box over the mirror reflection at upper right) less orange. Comparing the mirror region in BEFORE and AFTER, the wall and fixtures inside the box look the same, with at most a very faint cooling. The whole-frame difference is 0.3 and warmth is only -0.9, well below what a person would notice. The change is confined to a small area, but even there I cannot point to a clear shift toward neutral. Too subtle.

### m-032 — human Pass, judge Fail (false fail: too strict)

- Item: more vibrant → too much, pull it back (d17)
- Your reason: –
- Judge: Thread: first asked for more vibrant, then said that was too much and to pull it back. BEFORE here is the over-vibrant state and AFTER is the pulled-back result. Comparing the two, AFTER is slightly darker and a bit less saturated: the greens in the foliage and the water look a little more muted, and the blue boat is slightly less intense. The measured change is 4.2 with brightness -2.6, so something did change visibly, and the direction is right (less vibrant). However, the difference is modest and I have to look closely to see the muted colour. Foliage and boat look almost the same at a glance. For 'too much, pull it back' a person would expect a clearly visible reduction in colour intensity, and the main visible change reads as a darkening rather than a clear desaturation. It also darkens the image somewhat, which was not requested. The pull-back is too subtle and partly the wrong kind of change.

### m-049 — human Pass, judge Fail (false fail: too strict)

- Item: more vibrant → too much, pull it back (d17)
- Your reason: –
- Judge: Thread: first asked for more vibrant, then said that was too much and to pull it back. BEFORE here appears to be the vibrant version, and AFTER should be a toned-down version of it. Comparing the two, AFTER looks more saturated, not less. The greens in the foliage and water plants are richer and more yellow-green, the blue of the boat is deeper, and the sky and pink blossoms are punchier. The measured warmth is +2.1, so the frame moved warmer, not toward a muted look. The average pixel difference of 4.6 shows a visible change, but it points the wrong way for 'pull it back'. Brightness dropped slightly (-1.5), which does not make up for the added colour intensity. The result goes the opposite way from what the follow-up asked.

