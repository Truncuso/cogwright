---
description: "Spec authoring via the goalforge chain — scaffold a new feature with goalforge-capture, then propose and ratify spec.md with goalforge-spec. Human-gated spec→ready ratification. First step of the chain."
---

# /spec

> Child skills: `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` in the installed plugin, or `packages/goalforge/<child>/SKILL.md` on a direct load from the source package (`${CLAUDE_PLUGIN_ROOT}` unset).

Entry point of the goalforge chain: `/spec → /plan → /implement → /verify`.

`/spec` produces a written, reviewed `spec.md` under `<PLANS_ROOT>/<feature>/`.
It writes no code.

## Arguments

`$ARGUMENTS` = a one-line description of what to build. If empty, ask the user
for it before starting.

## Routing

`goalforge-capture` and `goalforge-spec` are PRIVATE children of the `goalforge`
package: they do not trigger by discovery and have no separate Skill-tool name.
Execute them by reading their `SKILL.md` directly and following the procedure
in-session — `${CLAUDE_PLUGIN_ROOT}/skills/capture/SKILL.md` and
`${CLAUDE_PLUGIN_ROOT}/skills/spec/SKILL.md`. Delegating through the
`goalforge-run` orchestrator (`${CLAUDE_PLUGIN_ROOT}/skills/run/SKILL.md`) is
the alternative when the whole chain should be driven end-to-end.

On the attended path, capture and spec are one alignment session: no stop between
them. The human is asked the alignment questions once, in the same conversation
that captures the idea (`goalforge-spec` Step 2a). If the `interview` skill is
absent, it asks the same questions with `AskUserQuestion`. If the `alignment`
preset is unknown, it re-invokes the front door with `preset: spec-grill` in the
same turn and says so in one line. No fallback advances status.

**If no `<PLANS_ROOT>/<feature>/` folder exists yet for the described idea:**

1. Run `goalforge-capture` (its intake grill is folded into the alignment session) — scaffolds `<feature>/overview.md` with frontmatter
   metadata, captures the raw idea, and creates the feature folder in the flat
   layout at `status: draft`.
2. Run `goalforge-spec` — a design pass producing `<feature>/spec.md`: the goal
   object (`outcome` + `verification.command` + `verification.behaviors[]`), the
   `## Interface Contract` sections later WPs slice, and the `register:`
   (`spike | production`) that sets the rigor for the whole feature.

**If the feature folder already exists (resuming or refining):** run
`goalforge-spec` on it — it updates or completes `spec.md` in place.

`<PLANS_ROOT>` resolves per `${CLAUDE_PLUGIN_ROOT}/references/schema.md`
§PLANS_ROOT resolution.

## Human gate (spec → ready)

- `goalforge-spec` writes the proposal (`spec.md` at `draft -> spec` for a
  first spec; a `respec/<YYYY-MM-DD>-<slug>/` proposal for a revision) and
  presents it to the user.
- **Wait for explicit user approval** before the feature status advances:
  the ratification on `spec → ready` is the single spec-approval gate. The
  reply approves the alignment first (`goalforge-alignment.sh approve`); a
  refusal leaves the feature at `spec`.
- If the user requests changes, loop `goalforge-spec` until they approve.
- A WP leaves `/spec` at `status: spec` ONLY when both its **outcome** and its
  **verification method** are written. Unresolved unknowns keep it at `draft`.

## Rules

- No code. Terminal state: an approved `spec.md` and a feature at
  `status: ready`, ready for `/plan` to decompose it into WPs at `status: spec`.
- Layout is FLAT: `<PLANS_ROOT>/<feature>/<wp>/` — no lifecycle folders.
- Next: `/plan` (decompose + harden).
