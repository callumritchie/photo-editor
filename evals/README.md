# Assist evals

These check that Fixtone's AI features give *good* answers, not just answers that parse. This is a personal project with one user, so the datasets are small, you are the only labeller, and runs are cheap.

## What's checked

| Suite | Cases | Checks (code, `crates/evals/src/checks.rs`) |
|---|---|---|
| `describe` | 20 | Direction per slider, size bounds for words like "a touch", untouched sliders, no change when nothing is needed, no change plus a reason for impossible requests, and that "a bit less" shrinks the last answer (same sign, smaller). |
| `selection` | 10 | Local or inverse mask direction, global sliders left alone, crop keeps the selection and is centred on it. |
| `coach` | 6 | At most three observations, quoted clipping % and luma match the measured preview, clipping only cited where there is some, known sections. |
| `collections` | 10 | Expected rules present (field, op, value), "not possible" gives no rules, match mode. |
| My style | your catalog | Leave-one-out mean error per slider, against your defaults and the mean of your other edits. |

The cases live in `cases/*.jsonl`. They were built from dimension tuples (generate-synthetic-data skill) and approved by hand. Photos are the CC0 samples in `fixtures/raw` (`scripts/fetch-samples.sh`).

## Running

```sh
pe eval run                         # replay cached answers: free, no key, no raw files
pe eval run --suite describe --live # ask Claude for missing or stale cases (needs ANTHROPIC_API_KEY)
pe eval run --judges                # also run the validated LLM judges (pins, coach); needs the raw files, --live for new items
pe eval traces                      # summarise your own Assist log
pe eval style ~/Pictures/Fixtone.pecat  # score Auto (my style) on a temporary copy of your catalog
pe eval review                      # before/after previews for the latest run, then:
python3 evals/review/server.py evals/runs/<run>   # the review app on http://localhost:8791
```

**The review app** (error-discovery) shows each case: the before and after previews (masks aren't rendered, so selections show their box and suggested crop instead), the conversation, and the code checks. Select any of Claude's text and type a note; notes sit in the margin. **Overview** shows every case at a glance. **Failure modes** groups your notes into modes, and lists Claude's suggestions for you to accept or dismiss. Notes are saved in `<run>/error_discovery_data/` as you go.

- A run writes `runs/<time>/summary.md` (pass rates, failures) and `traces.jsonl` (each answer with its checks). Both are git-ignored.
- `cargo test -p pe-evals` replays the cache. A case whose request changed since it was cached (prompt, schema, slider table) reports "needs a live run" and doesn't fail the test. A failing case that is still being worked on goes in `known-failures.txt`, one id per line.

## Cost

`--live` prints an estimate first and stops at `--max-spend` (default $1). The model is `--model` (default Sonnet 5.5, about $0.02 per photo request). Answers are cached in `cache/<suite>/<case>-t<turn>.json`, so a re-run only pays for cases whose request changed. The cache is committed: it holds Claude's answers about CC0 photos only.

## Your Assist log

The app keeps `~/Library/Application Support/Fixtone/assist-traces.jsonl` (Settings › AI › Assist log). Each line is either a request (prompt, history, selection, settings, Claude's answer, cost) or its outcome (applied with the ticks turned off and the Amount, discarded, or followed up). Outcomes are free labels: a run of discards on one kind of request is where to look.

The log has no images, no key and no folder names, and it never leaves your Mac. To review it with error-discovery, copy it into `local/` (git-ignored). Never commit it.

## Workflow (evals-skills)

1. **Error analysis first.** Run error-discovery over a live run's `traces.jsonl` plus your log, write the failure modes in `FAILURES.md`, then add a code check and cases for each (write-code-eval).
2. **A prompt change** in `crates/assist/src/lib.rs` needs a `--live` re-run of the affected suite, showing the target check improve and nothing else regress.
3. **An LLM judge only for something code can't check**, built with write-judge-prompt and calibrated against your own labels with validate-evaluator. Three exist ([`judges/`](judges/README.md)): pins and coach passed an unseen test (TPR and TNR at least 0.8) and run with `--judges`; "result matches the request" didn't, so it doesn't run.
4. **Re-audit** with eval-audit after big changes.
