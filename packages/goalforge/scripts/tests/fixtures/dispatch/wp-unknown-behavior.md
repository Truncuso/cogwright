---
name: wp-fixture-unknown-behavior
title: "Known-bad fixture: a checklist item cites a behaviour id that behaviors does not hold"
status: ready
schema_version: 6
register: production
severity: MEDIUM
task_type: code
parallel: false
owned_files:
  - src/alpha/
goal:
  outcome: "fixture: the compiler refuses this work package"
  verification:
    strategy: deterministic
    command: "bash scripts/tests/goalforge-workflow-compile.test.sh"
    behaviors:
      - id: f1
        given: "this fixture"
        when: "goalforge-workflow-compile.py runs"
        then: "it exits 2 and names the unknown id"
        oracle: "scripts/tests/goalforge-workflow-compile.test.sh"
---

## Checklist

- [ ] T1 cites a known id {files: src/alpha/one.ts} [f1]
- [ ] T2 cites a known and an unknown id {files: src/alpha/two.ts} [f1, f9]
