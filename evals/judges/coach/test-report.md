# Judge `coach` on test (16 items, claude-sonnet-5-5)

| | Judge Pass | Judge Fail |
|---|---|---|
| **Human Pass** | 10 | 1 |
| **Human Fail** | 0 | 5 |

| | TPR (human Pass → judge Pass) | TNR (human Fail → judge Fail) |
|---|---|---|
| All items | 91% (10/11, 95% CI 62–98%) | 100% (5/5, 95% CI 57–100%) |
| Real answers only | 90% (9/10) | – (0/0) |

Deliberate fails (made by spoiling a real answer) are easier to catch than real ones, so the
real-only row is the honest TNR when it has enough Fail labels.

## Disagreements

### c-056 — human Pass, judge Fail (false fail: too strict)

- Item: A strong orange cast (warm lean +52.8) turns the white walls and worktop amber. (c02)
- Your reason: –
- Judge: Claims a strong orange cast that turns the white walls and worktop amber. The photo shows a bathroom with a wall-mounted hairdryer, white-ish walls and a beige/pink marble counter. The walls look a warm cream or light peach and the counter is a soft tan, which is a mild warm tungsten tint. The walls are not amber or strongly orange, and the metal and white fixtures stay fairly neutral. 'Strong orange cast' overstates what is visible, since a viewer would call it mildly warm rather than strongly orange.

