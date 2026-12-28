---
description: "Execute ONE work package via goalforge-execute: build its checklist in the session or through one dispatched owner when that pays, run the WP verification command, land exactly one commit, and leave the WP at `implemented`. Quality sign-off is /verify. With no argument, picks the next ready WP whose dependencies are satisfied. NOT the whole chain — that is /goalforge-run; decomposing a spec is /plan."
---

# /implement

> Child skills: `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` in the installed plugin, or `packages/goalforge/<child>/SKILL.md` on a direct load from the source package (`${CLAUDE_PLUGIN_ROOT}` unset).

Execute a work package through the full goalforge sub-cycle.

## Arguments

`$ARGUMENTS` = WP identifier (e.g. `wp-03-resolver-core`). If empty, picks the
next `status: ready` WP in the current feature whose `depends_on` are all
satisfied.

## Routing

`goalforge-execute` is a PRIVATE child of the `goalforge` package: it does not
trigger by discovery and has no separate Skill-tool name. Execute it by reading
`${CLAUDE_PLUGIN_ROOT}/skills/execute/SKILL.md` directly and following the
procedure in-session. Delegating through the `goalforge-run` orchestrator
(`${CLAUDE_PLUGIN_ROOT}/skills/run/SKILL.md`) is the alternative when the whole
chain should be driven end-to-end.

Run `goalforge-execute` on the named (or auto-selected) WP:

1. Reads `<wp>/overview.md` — asserts `status: ready` (or resumes an
   `executing` WP); aborts on any other status.
2. Builds the `## Checklist` in the session, or dispatches it to one owner at an
   explicitly resolved model + effort when that pays. Batches that do not commit
   are used only for more than 8 owned files, or disjoint `{files:}` + `parallel: true`.
3. Runs the WP's `goal.verification.command` after each finished attempt, records
   the result, and asks `goalforge-stuck.sh` after a failure whether to go on.
4. Lands exactly ONE conventional commit and advances the WP to `implemented`.

`/implement` never writes `status: verified` — gates A/B/C in `/verify` do.
One WP at a time. Decide open points alone and record them. The only exceptions are the
seven come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`.

## Rules

- The WP is the unit of work; never widen scope mid-execution.
- Feature layout is flat: `<PLANS_ROOT>/<feature>/<wp>/`, resolved per
  `${CLAUDE_PLUGIN_ROOT}/references/schema.md` §PLANS_ROOT resolution.
- Next: `/verify` (runs `goalforge-verify` — `implemented → verified`).
