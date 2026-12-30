---
name: complete-behaviors-wp
title: "known-good V9 fixture: every behaviour has an oracle, one as a block value, one in flow style"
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
    behaviors:
      - id: b1
        given: "an empty list"
        when: "total runs"
        then: "it prints 0"
        oracle: "tests/total.sh, case empty"
      - id: b2
        given: "a list with one number"
        when: "total runs"
        then: "it prints the number"
        oracle: >-
          tests/total.sh,
          case one
      - {id: b3, given: "a word", when: "total runs", then: "it exits 2", oracle: "tests/total.sh, case word"}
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
