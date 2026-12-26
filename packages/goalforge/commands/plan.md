---
description: "Decompose the current feature's spec.md into work packages via goalforge-decompose, then harden WPs to ready via goalforge-harden. Asks for your approval of a WP only where neither room nor the auto-advance predicate covers it. Writes no code."
---

# /plan

> Child skills: `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` in the installed plugin, or `packages/goalforge/<child>/SKILL.md` on a direct load from the source package (`${CLAUDE_PLUGIN_ROOT}` unset).

Decompose and harden the current feature's spec into work packages before any
code is written.

## Routing

`goalforge-decompose` and `goalforge-harden` are PRIVATE children of the
`goalforge` package: they do not trigger by discovery and have no separate
Skill-tool name. Execute them by reading their `SKILL.md` directly —
`${CLAUDE_PLUGIN_ROOT}/skills/decompose/SKILL.md` and
`${CLAUDE_PLUGIN_ROOT}/skills/harden/SKILL.md` — and following the procedure
in-session. Delegating through the `goalforge-run` orchestrator
(`${CLAUDE_PLUGIN_ROOT}/skills/run/SKILL.md`) is the alternative when the whole
chain should be driven end-to-end.

1. **`goalforge-decompose`** — reads the feature's `spec.md` (feature must be at
   `status: ready`) and produces WP folders with frontmatter-first `overview.md`
   files. Layout is FLAT — no lifecycle folders. For a **single mid-flight WP
   add**, use `goalforge-decompose --add-wp`; `goalforge-redecompose`
   (`${CLAUDE_PLUGIN_ROOT}/skills/redecompose/SKILL.md`) handles restructures.
2. **`goalforge-harden`** — offered after decomposition. Drives open questions
   to zero (a question may stay open only as a recorded `[risk-accepted]`
   risk), appending findings to each WP. Advances WPs from `spec → hardened`, then
   takes the `hardened → ready` gate.

Show the decomposed plan and go on to harden. At `hardened → ready`, harden tries three doors
in this order (conditions: `${CLAUDE_PLUGIN_ROOT}/skills/harden/SKILL.md`):

- **Room:** an approved `alignment.md` covers the WP. It advances with `--mode room`.
- **Auto-advance:** the predicate in `${CLAUDE_PLUGIN_ROOT}/references/state-machine.md` §Policy covers the WP. It advances with `--mode auto`.
- **Your approval:** neither room nor the auto-advance predicate covers the WP.
  Only then ask for the per-WP approval, wait for an explicit yes (not a come-back), and advance with `--mode human`.

Everywhere else the agent decides alone and records the decision, except for the seven
come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`.

## Rules

- No code. Terminal state is a set of WPs at `status: ready` (or `hardened`
  pending the approval gate).
- Feature layout is flat: `<PLANS_ROOT>/<feature>/<wp>/`, resolved per
  `${CLAUDE_PLUGIN_ROOT}/references/schema.md` §PLANS_ROOT resolution.
- Next: `/implement` (runs `goalforge-execute` on the next `ready` WP).
