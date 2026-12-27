---
description: "Drive the whole goalforge chain end-to-end via the goalforge-run driver — capture, spec, decompose, harden, execute, verify — entering the one step the target status admits, resuming mid-chain, with --dry-run support. Use when the chain should run end-to-end rather than one stage at a time."
argument-hint: "[<feature-or-wp-slug>] [--dry-run]"
---

# /goalforge-run

> Child skills: `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` in the installed plugin, or `packages/goalforge/<child>/SKILL.md` on a direct load from the source package (`${CLAUDE_PLUGIN_ROOT}` unset).

The PUBLIC pin for `goalforge-run`. The driver is a PRIVATE nested child:
discovery is one level deep, so `Skill(skill: "goalforge-run")` answers "Unknown
skill" — do not retry that call. This command is its only entry.

## Steps

1. Read `${CLAUDE_PLUGIN_ROOT}/skills/run/SKILL.md` by path and follow the
   procedure in-session. Its sibling `chain.yaml` declares the step sequence;
   `goalforge-run` never reorders or extends it.
2. Parse `$ARGUMENTS`: an optional feature or WP slug, and an optional
   `--dry-run` literal.
   Empty slug → ask the user which feature to drive (not a come-back).
3. **`--dry-run`** — resolve and print the dispatch plan with no side effects
   (no files written, no subagents dispatched). The deterministic gate is:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/skills/run/scripts/goalforge-router.sh" --dry-run <feature>
   ```
   It prints one `RESOLVED`/`UNRESOLVED` line per chain step and exits non-zero
   if any step is unresolved. `UNRESOLVED` contains the substring `RESOLVED`, so
   guard any count with `! grep -q UNRESOLVED` — the exit code is authoritative.
   Exit codes: 0 all steps resolved; 1 an unresolved step, or chain.yaml
   missing, unparseable or empty, or the plans-root helper missing; 2 usage;
   3 feature directory not found under any candidate plans root. The router
   checks for a feature directory only, so a WP slug now exits 3.
4. Otherwise run the chain from the step matching the target's current
   `status:`, honouring each step's `precondition:` and `human_gated:` flag.
   The gate of harden needs your approval only where neither room nor the
   auto-advance predicate covers the WP.

## Rules

- `/spec`, `/plan`, `/implement`, `/verify` remain the stage-at-a-time entry
  points; prefer them when only one stage is wanted.
- Your approvals are `spec → ready` and each `hardened → ready` that the run may not
  take itself; an approved `alignment.md` gives it room for the second kind. The run
  waits for a missing approval (not a come-back).
- Between approvals the run decides alone and records it. It returns only for the
  seven come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`.
- A failed verify gate sends the WP back to `executing` for one fix round. Verify calls
  another provider only when verify's trigger holds, and never unattended.
- `<PLANS_ROOT>` resolves per `${CLAUDE_PLUGIN_ROOT}/references/schema.md`
  §PLANS_ROOT resolution.
