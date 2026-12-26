# fixture: bad-decoy-heading-prefix
# known-bad for b1 (codex second opinion) — a complete decoy table sits under
# a heading that only STARTS with "## Concern-class ownership table"; the real
# table below lacks `depends-on-direction`. A prefix-matching heading regex
# parses the decoy and exits at its blank line (false GREEN); the exact-heading
# anchor skips the decoy and catches the real table's missing class (RED).

## Concern-class ownership table example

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
