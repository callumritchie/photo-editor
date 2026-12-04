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
6. Run once on `--split test` and record the result. No changes after that.

Verdicts are cached in `<judge>/cache` by a key over the prompt, examples, item and model, so re-runs
replay for free. Images live in `img/` (not committed; `pe eval judge items` rebuilds them).
