---
name: run
description: "Chain driver for the goalforge stages: capture → spec → decompose → harden → execute → verify. Reads the target's on-disk `status:` and enters the one step that status admits; supports --dry-run. Use it to drive a feature end-to-end; for a single stage, use the entry command for that stage."
metadata:
  skill-kind: preference
  version: 2.3.0
hooks:
  Stop:
    - hooks:
        - type: command
          command: "$HOME/.claude/hooks/skill-trace.sh goalforge-run:stop"
---

# goalforge-run

Sibling `chain.yaml` declares the step sequence; never reorder or extend it here
(that is `/skill-improve`). `<PLANS_ROOT>` resolves per
`${CLAUDE_PLUGIN_ROOT}/references/schema.md`.

## Steps

1. Resolve the target: a feature slug (chain entry) or a WP slug (mid-chain).
2. Read its on-disk `status:` and enter the single step that status admits:

   | `status:` | target | next step | child skill | gate |
   |---|---|---|---|---|
   | *(none yet)* | feature | capture | `goalforge-capture` | — |
   | `draft` | feature | spec | `goalforge-spec` | human |
   | `spec` | feature | spec (ratify) | `goalforge-spec` | human at `spec → ready` |
   | `ready`, no WPs | feature | decompose | `goalforge-decompose` | auto |
   | `ready` / `active` / `executing`, with WPs | feature | the row of its next runnable WP | — | — |
   | `ready` / `active` / `executing`, every WP complete and at least one `verified` | feature | integration review | `goalforge-verify` | auto |
   | `completed` / `archived` | feature | — | — | complete |
   | `spec` | WP | harden | `goalforge-harden` | human at `hardened → ready` |
   | `hardened` | WP | harden (re-entry) | `goalforge-harden` | human at `hardened → ready` |
   | `ready` / `executing` | WP | execute (resume) | `goalforge-execute` | auto |
   | `implemented` | WP | verify | `goalforge-verify` | auto |
   | `verified` / `abandoned` / `archived` | WP | — | — | complete |

   A WP is complete when it is `verified`, `abandoned` or `archived`. It is runnable when it is not
   complete, every WP in its `depends_on` is complete and it has no open `stuck`
   (`goalforge-stuck.sh --open <wp-dir>` exits 0). The integration review is due when every WP is
   complete and at least one is `verified`. It is step 2 of §Completion in `goalforge-verify` and alone
   sets `completed`.

3. Run that step by reading `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` and
   following it in-session.
4. On return, re-read `status:` and repeat with the next step or the next WP until
   every WP is complete and the integration review, when due, has run, a human gate needs an answer,
   or a come-back is raised.
5. `--dry-run`: print each step, its resolved skill path, its precondition, and
   whether the target satisfies it. Zero side effects — no files written, no
   subagents dispatched, no status mutated.
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/run/scripts/goalforge-router.sh" --dry-run <feature>
   ```

## Human gates and come-backs

The two human gates of the table are approvals, not come-backs. Everywhere else the run decides
alone, records the decision and continues, except for the seven come-backs in
`${CLAUDE_PLUGIN_ROOT}/references/come-backs.md` (ids, stop mapping, procedure). Attended and
unattended runs, and room: `${CLAUDE_PLUGIN_ROOT}/references/autonomy-policy.md`.

- **`spec → ready`:** ask for the approval; unattended, park (not a come-back).
- **`hardened → ready`:** with an approved `alignment.md`, try `--mode room` first. When
  the script refuses and the auto-advance predicate fails too, ask for the per-WP
  approval; unattended, park at `hardened` (not a come-back).
- **Dependency deadlock:** no WP can run because each open one has an unmet `depends_on`.
  Stop and report the blocking dependency (come-back: `stuck`).
- **Open `stuck`:** skip the WP and go on with the next runnable one.
  When only WPs with an open `stuck`, or WPs behind them, are left, report them (come-back: `stuck`).
  Their `come_back.raised` rows exist already: emit no second one.
- **Open `stuck` of the feature** (`wp` is `null` in its row; step 5 of the procedure says when it is open):
  the run ends for the feature, and the integration review does not start again before an answer of the human other than `stop` (come-back: `stuck`).
- **Status matches no step:** try one repair: run `goalforge-transition.sh` with a `--reason` and, as the
  target, the `to` status of the last row of this WP or feature in the transition ledger, which also holds the
  rows of the others (`${CLAUDE_PLUGIN_ROOT}/references/schema.md` names the file).
  The script does not move anything out of a status it does not know; such a refusal is the failed attempt.
  When the script refuses, or the status still matches no step: stop (come-back: `stuck`).
  Never hand-edit `status:`, even when the right value looks obvious; the ledger would no longer match.
- **A push, a pull request or a release looks like the next step:** stop (come-back: `boundary`).

## Bounds

A run never pushes: never `git push`, never open or close a PR — publishing is the
human's call after the run. A run is bounded only by the 2-round harden cap,
`SDD_WP_TOKEN_CEILING` in execute and verify, the human gates and the come-backs;
there is no iteration limit.

## Workflows

`run/workflows/` holds the compiled Workflow scripts — the output of
`scripts/goalforge-workflow-compile.py`, one `run/workflows/<wp>.js` per work
package. `goalforge-execute` compiles the WP checklist into that file and
launches it through the Workflow tool; nothing in this directory is
hand-edited.

## Gotchas

- Routing keys entirely off the on-disk `status:` — a hand-edited or drifted
  value matches no step. Repair the status as above; never guess a step.
- The status is re-read at every resume: a parallel session that advanced the WP
  moves the entry point under you. Re-check before resuming a suspended chain.
