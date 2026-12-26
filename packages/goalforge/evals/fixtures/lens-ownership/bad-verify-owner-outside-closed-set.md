# fixture: bad-verify-owner-outside-closed-set
# known-bad for b2 (F2) — `contract-slice`'s verify owner is `Gate D`,
# a value outside the closed set {Gate A, Gate B, Gate C}. Every other cell
# is valid so this fixture's sole defect is that one owner.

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
| `contract-slice` | harden G3 | Gate D |
| `depends-on-direction` | harden G3 | Gate C |
