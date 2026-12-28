---
name: no-behaviors-wp
title: "known-bad V9 fixture: production, deterministic, no behaviors"
status: spec
schema_version: 6
register: production
severity: LOW
task_type: code
depends_on: []
owned_files: [src/total.py]
parallel: false
contract_slice: [C1]
human_required: null
plan: preharden-lint-fixtures
goal:
  outcome: "fixture outcome"
  verification:
    strategy: deterministic
    command: "bash tests/total.sh"
goal_approved_version: null
---

## Goal

fixture outcome

## Verification

`bash tests/total.sh`

## Owned Files

src/total.py

## Depends On

None

## Checklist

- [ ] T1 do a thing {files: src/total.py} [b1]

## Open Questions

None

## Decisions

- none yet

## Goal Changelog

- v1 2026-12-28 — created
