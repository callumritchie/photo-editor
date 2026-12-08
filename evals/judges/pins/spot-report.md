# Judge `pins` on spot (10 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 5 | 0 |
| **Human Fail** | 0 | 5 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 100% (5/5, 95% CI 57–100%) | 100% (5/5, 95% CI 57–100%) |
| Real answers only | 100% (5/5) | 100% (3/3) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

None.
