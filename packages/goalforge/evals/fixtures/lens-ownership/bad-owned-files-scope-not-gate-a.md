# fixture: bad-owned-files-scope-not-gate-a
# known-bad for b2 — `owned-files-scope`'s verify owner is `Gate B`
# instead of the pinned `Gate A` (Gate A step 3 is the owned_files boundary
# check; human ruling 2026-09-24).

## Concern-class ownership table

| Concern class | Harden owner | Verify owner |
| --- | --- | --- |
| `correctness` | harden G3 | Gate B |
| `error-handling` | harden G3 | Gate B |
| `complexity-delta` | harden G3 | Gate B |
| `root-cause-ai-slop` | harden G3 | Gate B |
| `goal-measurability` | harden G3 | Gate C |
| `verification-coverage` | harden G3 | Gate C |
| `owned-files-scope` | harden G3 | Gate B |
| `contract-slice` | harden G3 | Gate C |
| `depends-on-direction` | harden G3 | Gate C |
