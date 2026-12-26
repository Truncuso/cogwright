# fixture: bad-unowned-class
# known-bad for b1 — `correctness`'s harden cell is empty (unowned).

## Concern-class ownership table

| Concern class | Harden owner | Verify owner |
| --- | --- | --- |
| `correctness` |  | Gate B |
| `error-handling` | harden G3 | Gate B |
| `complexity-delta` | harden G3 | Gate B |
| `root-cause-ai-slop` | harden G3 | Gate B |
| `goal-measurability` | harden G3 | Gate C |
| `verification-coverage` | harden G3 | Gate C |
| `owned-files-scope` | harden G3 | Gate A |
| `contract-slice` | harden G3 | Gate C |
| `depends-on-direction` | harden G3 | Gate C |
