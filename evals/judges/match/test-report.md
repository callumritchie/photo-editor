# Judge `match` on test (18 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 8 | 1 |
| **Human Fail** | 7 | 2 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 89% (8/9, 95% CI 56–98%) | 22% (2/9, 95% CI 6–55%) |
| Real answers only | 88% (7/8) | 0% (0/5) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### m-076 — human Fail, judge Pass (false pass: too lenient)

- Item: brighter → and cooler too (d16)
- Your reason: looks slightly brighter but not much cooler
- Judge: Asked for brighter, then cooler too. AFTER is clearly brighter than BEFORE: the dune grass, sand path and shadowed foreground are lifted, and the dark clouds are lighter. The measured brightness is +15.1, so this is obvious at a glance. AFTER is also cooler: the golden-yellow grass has turned toward a grey-green, the sand is more neutral and the sky and sea are bluer (warmth -9.2). Both directions are visible and strong enough. Highlights on the white clouds stay detailed and are not blown out. Shadows are lifted without obvious haze, and the corners and edges look clean. Nothing unrequested is noticeably harmed.

### m-078 — human Fail, judge Pass (false pass: too lenient)

- Item: lift the shadows a bit (d12)
- Your reason: shadows looks prety much the same
- Judge: Asked to lift the shadows a bit. The measured change is an average pixel difference of 4.9 with brightness +5.1, which is above the threshold where a change is visible. Comparing region by region, the dark gaps between the leaves and the bark look lighter and show a little more detail in AFTER. The colour chart and the white flowers stay about the same, so the lift is confined to the dark areas. The change is modest, as 'a bit' allows, but I can point to it. Warmth barely moved (+0.7), so there is no colour cast. I see no clipping, haze or lost detail at the edges or corners. This is very close to the earlier passing example for the same photo and request.

### m-079 — human Fail, judge Pass (false pass: too lenient)

- Item: brighter → and cooler too (d16)
- Your reason: only looks very slightly cooler and brigher.
- Judge: Asked for brighter, then cooler too. AFTER is clearly brighter than BEFORE: the dune grass, sand path and shadowed foreground are lifted, and the sky is lighter (measured brightness +14.6). It is also visibly cooler: the golden-yellow grass now looks greyer and greener, the sand is more neutral, and the sky and sea lean bluer (warmth -9.2). Both changes go the right way and are obvious side by side. The clouds and bright highlights are not blown out, there is no haze at the edges or corners, and detail in the grass is kept. Nothing got noticeably worse.

### m-087 — human Fail, judge Pass (false pass: too lenient)

- Item: make it more dramatic (d20)
- Your reason: –
- Judge: Asked to make the photo more dramatic. AFTER is darker overall (brightness -4.0), with deeper shadows around the ball and fabric, and the ball's studs look a bit more contrasty and punchy against the dark surround. The direction is right: moodier, with stronger light-dark separation. The average pixel difference of 4.2 means the change is visible, though modest. Side by side, the dark corners and cloth are clearly deeper and the ball's highlights stand out more. No haze or reversed vignette at the edges, no blown highlights, no colour cast. Detail on the ball is preserved. Dramatic is a fairly strong request, but the change is noticeable and heads the right way without harm.

### m-089 — human Fail, judge Pass (false pass: too lenient)

- Item: brighter → and cooler too (d16)
- Your reason: –
- Judge: Asked for brighter, then cooler too. Compared with BEFORE, AFTER is clearly brighter overall: the dune grass, sand path and shadowed areas are lifted, and the sky and clouds are lighter. It is also clearly cooler: the golden-yellow grass has shifted towards a neutral, greenish-grey, and the sky looks bluer. The measured change agrees (brightness +14.6, warmth -9.2). Both changes go the right way and are easy to see side by side. The clouds stay detailed with no obvious blown highlights, no haze at the corners, and no visible colour damage. The result meets both requests together.

### m-090 — human Pass, judge Fail (false fail: too strict)

- Item: give it a faded film look (d08)
- Your reason: –
- Judge: Asked for a faded film look. AFTER clearly differs from BEFORE: the blacks are lifted to a milky grey (the dark right side of the package and the table are no longer deep black), contrast is lower, and colours are slightly muted with a mild warm tint. That is the classic faded film look, and it is obvious side by side (average difference 19.3, brightness +15.2). However, the edges and corners of AFTER show a light, hazy, greyish-pink wash, a reversed-vignette-like effect. Under the harm rule this counts as damage even in a stylised edit. Fading is expected to lift the blacks, but the corner haze goes beyond that and is noticeable, so I fail it.

### m-091 — human Fail, judge Pass (false pass: too lenient)

- Item: cooler → keep the skin tones natural (d19)
- Your reason: –
- Judge: Asked for a cooler image, then to keep skin tones natural. There are no people in the photo, so the follow-up changes nothing; the cooling is what counts. AFTER is visibly cooler than BEFORE: the walls have moved from a warm cream/orange to a more neutral, slightly blue-grey white, and the worktop is less orange. The measured warmth shift of -17 and average difference of 6.5 agree with this. The change is clear side by side and in the right direction. The photo is slightly darker (-2.3), which is minor. I see no clipping, new colour cast or lost detail, and the corners and edges are clean. The cooling is not extreme, and the marble counter still keeps a gentle warm tone, which suits the follow-up.

### m-093 — human Fail, judge Pass (false pass: too lenient)

- Item: cooler → keep the skin tones natural (d19)
- Your reason: no skin tones but still edited it
- Judge: Asked for a cooler look, with a follow-up to keep skin tones natural. There are no people in the photo, so the skin-tone request has no effect. AFTER is clearly cooler than BEFORE: the walls have gone from a warm cream/orange to a neutral white-grey, and the worktop is less orange and more beige. The measured warmth shift of -19 agrees with this. The change is easy to see side by side. The overall brightness drop is small (-2.9), and the photo still looks natural. There is no clipping, no colour cast, and no haze at the edges, so nothing got worse. The change goes the right way and is strong enough.

