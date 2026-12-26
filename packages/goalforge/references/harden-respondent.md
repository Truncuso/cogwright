# Harden G2 — the attended respondent

Loaded by `goalforge-harden` G2 (C7) when a human is present, for the open questions that fit
one of the seven come-backs in `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`. The agent
answers every other open question itself; the stage skill says how.

## 1. Resolve the engine

*Resolvable* := the `interview` skill (plugin `interview@cogwright`) is in the session skill listing.
Unresolvable: ask these questions yourself, one question at a time with `AskUserQuestion` (come-back: `goal-change`, or the id that the question fits).
If the call fails after the probe passed, report the unresolved skill in one line and fall back the same way; never stall G2.

## 2. Bind the sink before the interview starts

The signals contract makes sink binding the caller's job. Harden's sink is the WP's
`findings.md`; the `## Open Questions` bullets are what harden updates. Name both in the
framing, so the engine hands every wall back as a signal instead of degrading it to an
inline assumption.

## 3. Frame, then delegate

Hand the `interview` plugin skill the literal `preset: harden-facets` and framing prose
carrying the bullets of these questions verbatim, the WP goal block and the sink. The skill takes only
`preset:` (and an optional `pacing:`), so the framing is the only channel to the WP text;
question technique, pacing and the end of the interview stay with the engine.

## 4. Apply what comes back

The engine edits no WP; harden applies the answers.

| Outcome | Harden writes |
|---|---|
| a bullet the human settled | the bullet marked `[resolved]`, a `findings.md` resolution row with `answered_by: human` |
| `RESOLVED_TERM` | the term folded into the facet prose it settles; one `findings.md` line |
| `ADR_CANDIDATE` | routed to `adr-write` when resolvable (spec carries these to harden), else a `findings.md` line `ADR_CANDIDATE: <claim> — <why>` |
| `HANDOFF_SUGGESTION: deferred` | the bullet marked `[deferred]` |
| any other `HANDOFF_SUGGESTION` | the bullet stays open; its `QUESTION` line copied to `findings.md` (`high-fidelity`: spike candidate per `fidelity.md`) |

A goal-facet answer changes `goal.outcome` or `goal.verification` only through G4's
goal-changelog row.

## 5. Goal-facet questions park

An agent respondent may not defer or narrow a question whose answer changes a
goal facet (`goal.outcome`, `goal.verification`); that question parks harden (come-back: `goal-change`).
Rule: `harden/references/harden-rules.md`.
