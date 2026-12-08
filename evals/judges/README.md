# LLM judges

Code checks (`crates/evals/src/checks.rs`) cover what can be measured: slider direction, untouched
sliders, crop geometry, quoted numbers. Three things need eyes, so each has a judge that checks that
one thing, Pass or Fail, writing its critique before its verdict:

| Judge | Question | Sees |
|---|---|---|
| `match` | Does AFTER do what was asked (direction, visible, nothing else harmed)? | the request(s), BEFORE and AFTER |
| `pins` | Is the note's pin on the thing the note names? | the note, the photo with the pin as an amber ring |
| `coach` | Is the coach's observation true of the photo? | the observation and its section, the photo |

A judge is trusted only once it agrees with human labels. The steps (from the `write-judge-prompt` and
`validate-evaluator` skills):

1. `pe eval judge items` builds about 50 items per judge from the saved answers in `evals/runs`,
   including deliberate fails made by spoiling real answers (a reversed slider or a change cut to 15%,
   a pin moved across the frame, an observation about a different photo). Deliberate fails are marked
   in `items.jsonl` but never shown while labelling.
2. `python3 evals/review/label.py` (http://localhost:8792): label each item Pass, Fail or Unsure,
   with a reason where it helps. Saved to `<judge>/labels.json`.
3. `pe eval judge split --judge <j>`: train (about 15%, the only source of few-shot examples), dev
   (about 45%, to iterate on) and test (about 40%, measured once). Fixed once made.
4. Write `<judge>/prompt.md` (task and Pass/Fail definitions) and `<judge>/fewshot.json` (2–4 train
   items with critiques, one borderline). The runner refuses a few-shot that isn't in train.
5. `pe eval judge run --judge <j> --split dev --live`: TPR (your Pass → judge Pass) and TNR (your Fail
   → judge Fail) with 95% intervals, for all items and for real answers only, and every disagreement
   in `<judge>/dev-report.md`. Iterate until both are at least 0.9 (0.8 at the least).
6. Run once on `--split test` and record the result. No changes after that. If the judge fails on
   test, fix it on dev and measure on a fresh batch (`pe eval judge batch --judge <j>`): a test split
   that has been looked at joins dev.

Verdicts are cached in `<judge>/cache` by a key over the prompt, examples, item and model, so re-runs
replay for free. Images live in `img/` (not committed; `pe eval judge items` rebuilds them).

## Results (2026-12-05, Sonnet 5.5, effort low)

| Judge | Test TPR | Test TNR | Status |
|---|---|---|---|
| `pins` | 93% (13/14, 95% CI 69–99%) | 83% (5/6, 44–97%) | Validated: runs with `pe eval run --judges` |
| `coach` | 91% (10/11, 62–98%) | 100% (5/5, 57–100%) | Validated, with a caveat: every Fail in its test set was a deliberate one |
| `match` | 89% (8/9, 56–98%) | 22% (2/9, 6–55%) | Retired: doesn't run (whole-photo test, 2026-12-05) |

Test sets are small (16–23 labelled items), so the intervals are wide. TNR rests on few Fail labels.

**How it went.**
- **First test.** match (45% TPR) and coach (67% TPR) failed on the first test split:
  - match misread follow-ups, thinking BEFORE was the middle step;
  - it judged crops, which code already checks exactly;
  - two of my labels were inconsistent with others for the same request, and I corrected them (recorded in `labels.json` with the old label).
- **Second test.** The first test split joined dev, and a fresh batch of 25 unseen items per judge became the new test. coach passed on it. match still failed: it is too strict on a small brightening inside a selected area (it can't see a local change it isn't told the size of).
- **match, third try, then retired.** Scoped to whole-photo requests (it had failed every selection item, and code checks cover selections), with prompt and examples frozen, it scored TPR 97% / TNR 85% on dev and was measured on 20 fresh items: TPR 89%, TNR 22%. It passed 7 of the 9 results I failed. Two reasons, both about the criterion rather than the prompt:
- "Too subtle" doesn't hold steady in my own labels. The same kind of change (lift the shadows a bit, about 5 on the 0–255 difference) passed in the first set and failed in this one.
- Some of my fails judge a turn, not the result ("keep the skin tones natural" with no people should change nothing, but the judge only sees the original and the end).

So "visible enough" stays with the code-based visibility measure, which is fitted to my review labels, and the turn-by-turn check stays with the code checks on follow-ups. The judge is kept in the repo, with its reports, but it doesn't run.

**Coach advice isn't judged.** I marked 27 coach items Unsure as "stylistic decision", so the judge checks only what an observation says the photo *is*, never the advice.
- **match measures the change.** match items carry the measured whole-frame change (pixel difference, brightness, warmth) as a reading aid. Without it, the judge called visible global shifts "the same".

**When to re-validate.** Re-run test on a fresh batch after any change to a judge's prompt or examples, the judge model, or the Assist prompts that produce what it judges.

**Spot-check after the F10/F11 prompt change (2026-12-05).** 16 items from the new answers (`pe eval judge batch --run <run>`, split `spot`): pins agreed 10/10 (5 Pass, 5 Fail), coach 6/6 (all Pass, so its TNR on new answers is untested).

**Using them.** `pe eval run --judges` runs the validated judges over the run's pins and coach observations. It reports the raw pass rate and the rate corrected for the judge's measured errors, θ = (p + TNR − 1) / (TPR + TNR − 1), with a 95% bootstrap interval over the judge's test labels. It is off by default, and verdicts are cached in `<judge>/cache`, so a replay is free.
