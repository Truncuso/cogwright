---
name: execute
description: "Run ONE work package from `status: ready` to `implemented`: build the WP checklist in the session or through one dispatched owner, run the deterministic verification, land exactly one conventional commit. Never writes `verified` — that edge belongs to goalforge-verify. TRIGGER: /implement <wp-path>, or when the chain reaches the execute step."
metadata:
  skill-kind: preference
  version: 3.3.0
hooks:
  Stop:
    - hooks:
        - type: command
          command: "$HOME/.claude/hooks/skill-trace.sh goalforge-execute:stop"
---

# goalforge-execute

## Contract

Reads a WP `overview.md` at `status: ready` and drives `ready → executing → implemented` = every `## Checklist` item done,
`goal.verification.command` green, one commit landed — not quality-signed-off: `verified` is written only by `goalforge-verify`.
`${CLAUDE_PLUGIN_ROOT}` is the package root; frontmatter, the status enum, and `<PLANS_ROOT>` live in `references/schema.md`.
Decide alone, record the decision, continue. The only exceptions are the seven come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md` (ids, stop mapping, procedure).

## 1 — Entry

1. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stuck.sh" --open <wp>` and start only on exit 0.
   Exit 3: a `stuck` is open; do not start before an answer other than `stop` is recorded (come-back: `stuck`; its row exists already).
   Read `<wp>/overview.md`. Already `executing` ⇒ re-entry: skip the transition (ticked boxes, the git log and the open findings in `<wp>/findings.md` are the resume state), continue at step 3.
2. Otherwise assert `status: ready` and advance; never hand-edit `status:`:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <wp> executing \
     --from ready --reason "goalforge-execute entry" --actor goalforge-execute
   ```
3. Read `register:`, `owned_files:`, `goal:`, `## Checklist`. There is no human gate here: `human_required:` and `severity: HIGH` were settled at `hardened → ready`.
4. Before any dispatch run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-harness-check.sh" <availability-file>`, the file written from this session's actual tool list (never a fixture); hard-required per `references/harness-dependencies.md`: Agent tool, git, python3, jq, flock, timeout, realpath, tar, PyYAML; a WARN names the lost fallback; a non-zero exit stops the run per §5 (exit 1 floor breach, exit 2 bad declaration) once one repair has failed (come-back: `stuck`).

## 2 — Register switch

- **`production`** — the deterministic gate is mandatory: tests come from
  `goal.verification.behaviors[]`, `goal.verification.command` must pass first.
- **`spike`** — the WP answers ONE design question; spike code is never merged,
  the findings doc is the deliverable and the content of the one commit, and the verdict comes from the declared `judge`/`human` strategy, never a deterministic run over spike code.

## 3 — Build it here, or delegate

Build the WP in this session from the goal, the reasons and the behaviors, or dispatch **one owner** when that pays: a
cheaper model can do the work from a checklist, or the work would fill this session's context. Split it into batches only
when `owned_files:` holds more than 8 entries, or when checklist items have pairwise disjoint `{files:}` sets AND the WP
is `parallel: true`. Batches return their work as DATA and **never commit**: the one WP commit is yours (step 6).
- **Checks.** Read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md` sections 1, 2 and 5 before a check is written, and section 4 before an existing test is touched.
- **Test author.** For `register: production` with `severity: HIGH` or `CRITICAL`, a dispatch sends the test author first, then the implementer (`references/brief.md`).
  A build in this session dispatches the test author first all the same. Batches get one test author for the whole WP before the first batch.

For a dispatch, resolve the worker from `references/dispatch.yaml`. The brief states model AND effort explicitly, never the agent default; blast radius or `severity: HIGH` raises the tier (detail: `references/dispatch-resolution.md`):
```bash
python3 "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-pick-agent.py" --task <wp>/overview.md --role implement
```
Its JSON fills `model`, `effort`, `provider`, `endpoint`, the owning agent, and the §4 `Expertise refs:` slot. For batches, compile the checklist with
`scripts/goalforge-workflow-compile.py` (`dispatch-resolution.md` §Workflow compile surface) and launch the emitted script through the Workflow tool (degradable, see `references/harness-dependencies.md`).
Emit `dispatch.launched` on dispatch and, on return, `dispatch.completed` carrying integer `tokens` and `tool_uses`, both through `goalforge-trace-emit` (call form in §5).

## 4 — The WP brief

One brief per dispatch, written in-session. No brief files, no task files. Return, escalation, fall-through, `goalforge-issue`: `references/brief.md`.
```
Role: implement <wp-slug> — <goal.outcome>.
Model: <model>   Effort: <effort>          (from pick-agent; not a default)
Owned files: <owned_files, or this batch's {files:} sets>.
Off-limits: every other path — a needed edit outside the set is a BLOCKED return.
Checklist: <the `## Checklist` lines verbatim, with {files:} and [behavior ids]>
Behaviours: <for each cited id: given, when, then and oracle, the text and not only the id>
Verification: run `<goal.verification.command>`; it must pass before you return.
Expertise refs: <the `expertise` list from pick-agent, verbatim>
Return: DATA — files changed, `red` lines, verification output, blockers. Do NOT commit.
Premise check: a referenced symbol, file, or invariant that does not exist is a
  BLOCKED return naming the exact `file:line` and the unmet premise — a
  first-class success outcome, not a failure to route around.
```

## 5 — Verify each finished attempt

When you believe the WP is complete, run `goal.verification.command` exactly as written, plus
repo lint and type check, and record the run as one gate A row, pass or fail. A test written
first that fails as intended, and a worker's own inner runs, get no row. Write the `red` lines, the worker's or your own, to
`<wp>/findings.md` under `## Red`: per behaviour the command and the failing output seen before the code, or why there is none. Gate C reads them.
`<wp-id>` is the name of the WP directory; the row must carry it, otherwise `goalforge-stuck.sh` cannot count the row.
```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-trace-emit" --feature-dir <PLANS_ROOT>/<feature> \
  --event '{"type":"gate.result","wp":"<wp-id>","gate":"A","result":"pass|fail","reason":"execute: <text>"}'
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stuck.sh" <wp>   # after every fail row
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stage-report.sh" execute <wp-id> --json <report.json> --feature-dir <feature>   # at a come-back
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stage-report.sh" execute <wp-id> --json <evidence.json> --feature-dir <feature>   # strategy: human, after a pass
```
- **Pass:** go to step 6; do not polish. With `strategy: human`, show the evidence and wait for the verdict first (come-back: `done`).
- **Fail:** `goalforge-stuck.sh` exit 0 means fix and run again; exit 3 means stop (come-back: `stuck`).
- **You give up an approach after a failure:** record an `approach-switch` with `goalforge-decision.sh` before you build the next.
- **The spec leaves something open:** decide, and record a `choice` or an `assumption` the same way.
- **A file outside `owned_files:` is needed, or a premise is false:** no edit, no stronger model; stop (come-back: `goal-change`).
- **A new library or tool would stay in the project:** stop before adding it (come-back: `new-dependency`).
- **Session tokens `>= SDD_WP_TOKEN_CEILING` (default `400000`):** stop (come-back: `boundary`).

At a come-back leave `status: executing`, append the reason to `<wp>/findings.md`, emit `finding.recorded`
(`wp` required) and follow the procedure in `come-backs.md`, also under `SDD_AUTONOMY=unattended`.
Record the human's answer to a `stuck` as step 5 of that procedure says, and go on only when `goalforge-stuck.sh --open` exits 0.

## 6 — The one commit

1. Commit only the tree whose last run passed; an edit after that run needs a new run.
2. Tick the completed `## Checklist` boxes in `<wp>/overview.md`.
3. Only where `scripts/goalforge-generate.sh` exists (cogwright maintainers), run it
   from the repo root to regenerate the `plugins/goalforge/` mirror (exempt gate A).
4. Stage `owned_files:`, plus that mirror when 6.3 ran; make **exactly one** conventional
   commit (`<type>(<scope>): <subject>`, <=72 chars, body for `feat`/`fix`, no AI
   co-author trailer); emit `commit.linked` with its sha. A fix round adds one commit.
5. Advance the status and hand off to `goalforge-verify`:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <wp> implemented \
     --reason "checklist complete; verification.command green" --actor goalforge-execute
   ```

## Gotchas

- **`verified` is never written here**: `goalforge-verify` is the sole authority for `implemented → verified`.
- **Batches never commit** — verify gate A checks `diff paths ⊆ owned_files` over the WP commit, and a worker that commits breaks it.
