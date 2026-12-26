# fixture: bad-missing-pinned-class
# known-bad for b1 — omits the T1-pinned `depends-on-direction` row entirely.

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
