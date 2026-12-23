---
description: "Verify a work package via goalforge-verify — gate A deterministic (lint, typecheck, verification command, diff within owned files), gate B one fresh-context review of the WP diff, gate C goal judge, with a second opinion when its trigger holds, then advances the WP from implemented to verified. Fourth step of the goalforge chain."
---

# /verify

> Child skills: `${CLAUDE_PLUGIN_ROOT}/skills/<child>/SKILL.md` in the installed plugin, or `packages/goalforge/<child>/SKILL.md` on a direct load from the source package (`${CLAUDE_PLUGIN_ROOT}` unset).

Verify a work package in the goalforge chain.

## Arguments

`$ARGUMENTS` = WP identifier (e.g. `wp-03-resolver-core`). If empty, verifies
the current or most-recently-executed WP.

## Routing

`goalforge-verify` is a PRIVATE child of the `goalforge` package: it does not
trigger by discovery and has no separate Skill-tool name. Execute it by reading
`${CLAUDE_PLUGIN_ROOT}/skills/verify/SKILL.md` directly and following the
procedure in-session. Delegating through the `goalforge-run` orchestrator
(`${CLAUDE_PLUGIN_ROOT}/skills/run/SKILL.md`) is the alternative when the whole
chain should be driven end-to-end.

Run `goalforge-verify` on the named WP:

1. Checks the precondition: the WP is at `status: implemented` (one commit
   landed, its verification command green). Any other status is refused.
2. Runs the three gates over the WP's cumulative diff — A deterministic (lint,
   type-check, `goal.verification.command`, every diff path inside
   `owned_files:`), B one review in a fresh context on a model other than the
   executor's, C the goal judge. Each gate emits a `gate.result` row.
3. Gate C takes a second opinion from another provider when the WP is
   production with severity HIGH or CRITICAL, or the goal judge's verdict is
   borderline or flipped; never unattended, and never from a provider that the
   rules of the repository or your own rules exclude. If the two disagree,
   you judge both verdicts (come-back: `done`).
4. On PASS: advances WP `status:` to `verified` and emits `wp.verified`. After
   the last WP it runs the whole-feature integration review.
5. On FAIL: records the findings in `<wp>/findings.md`, and `goalforge-stuck.sh`
   decides. A first failure sends the WP back to `executing` for one fix round.
   When the same gate fails again, the case returns to you (come-back: `stuck`).

## Rules

- No success claim without evidence. A WP reaches `status: verified` only
  through this command, on PASS.
- It decides open points alone and records them. The only exceptions are the
  seven come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`.
- Feature layout is flat: `<PLANS_ROOT>/<feature>/<wp>/`, resolved per
  `${CLAUDE_PLUGIN_ROOT}/references/schema.md` §PLANS_ROOT resolution.
- Next (on PASS): the next WP through `/implement`; the WP commit already exists.
