# fixture: bad-decoy-table-after-real
# known-bad for b1 (gate B N1) — the real table lacks `depends-on-direction`
# and a later table supplies it. Kills the mutant that re-arms after a blank
# line instead of exiting: it would union the later row into the real table
# (false GREEN); stopping for good at the first blank catches the gap (RED).

## Concern-class ownership table

| Concern class | Harden owner | Verify owner |
| --- | --- | --- |
| `correctness` | harden G3 | Gate B |
| `error-handling` | harden G3 | Gate B |
| `complexity-delta` | harden G3 | Gate B |
| `root-cause-ai-slop` | harden G3 | Gate B |
| `goal-measurability` | harden G3 | Gate C |
| `verification-coverage` | harden G3 | Gate C |
| `owned-files-scope` | harden G3 | Gate A |
| `contract-slice` | harden G3 | Gate C |

## Example

| Concern class | Harden owner | Verify owner |
| --- | --- | --- |
| `depends-on-direction` | harden G3 | Gate C |
