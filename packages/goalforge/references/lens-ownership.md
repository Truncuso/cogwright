# Lens Ownership

Every review concern class the goalforge chain checks has exactly one named
owner in each place that reviews: harden G3 (one reviewer, before the build) and
the verify gates (Gate A / Gate B / Gate C, on the build). This table is the
single home for that mapping — `harden/SKILL.md` and `verify/SKILL.md` point
here rather than restate it.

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

The one G3 reviewer owns every class. Verify owners are the literal gate
headings `Gate A`, `Gate B` and `Gate C` from `verify/SKILL.md`.

## Re-attribution rule

When `goalforge-g3-needed.sh` skips G3, no reviewer reads the WP before the build.
The verify owner in the same row then checks that concern on the build. Never record the
concerns of a skipped G3 as deferred or as an accepted risk.
