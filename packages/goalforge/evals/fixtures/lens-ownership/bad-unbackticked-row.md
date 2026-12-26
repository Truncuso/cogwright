# fixture: bad-unbackticked-row
# known-bad for b1 (S12) — an extra unbackticked class row duplicates
# `correctness`. The pre-fix, backtick-only extract_rows skips it (GREEN);
# the fixed extract_rows counts every `|` data row and catches the
# duplicate (RED). This fixture's sole defect is that trailing unbackticked
# row — every backticked row above it is valid.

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
| `depends-on-direction` | harden G3 | Gate C |
| correctness | harden G3 | Gate B |
