---
type: alignment
alignment_version: 1            # record version of this contract
feature: <feature>
created: YYYY-MM-DD
work_mode: build                # build | solve | explore | taste; only build has rules today
room:
  covers: [hardened->ready]     # enum, today one value; [] = no room
budget:                         # no script compares the spend with it; the agent does
  level: normal                 # quick | normal | thorough | open | exact
  estimate: {elapsed: PT6H, tokens: null}   # ISO-8601 duration; tokens int or null
  pace: finish-fast             # finish-fast | use-available
metric: null                    # solve mode: {command: "<cmd>", target: "<op value>"}
delivery: [decided-alone, evidence-for-done]   # what the human receives at done
---

<!-- Template: alignment v4 (frontmatter-first, flat layout) -->

## Why

<the human's reasons for this feature, in their words>

## What good looks like

<what the human will accept as done, beyond the spec's verification>

## Notes

<anything else the alignment session settled: taste, preferences, limits>
