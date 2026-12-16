# goalforge-harden — I1 rules

Loaded from `harden/SKILL.md` (one pointer line in its Gotchas). Each rule
below is binding at the gate it names; none adds a gate.

## Goal-facet questions park (G2, cut-C6)

An agent respondent (unattended, `answered_by: agent`) may not defer or
narrow an open question whose answer changes a goal facet — `goal.outcome`
or `goal.verification`. Marking it `[deferred]`, or answering a narrower
question than the one asked, is a facet answer in disguise. That question
parks: write it to `findings.md`, leave the bullet open, and stop at the next
human touchpoint. Same rule: `${CLAUDE_PLUGIN_ROOT}/references/harden-respondent.md`.

## Re-open a ready WP: `ready -> hardened` (cut-C7)

A WP already at `ready` that needs another harden pass (a goal edit, a new
BLOCK, a respec) is walked back through the single writer on the
evidence-gated edge, never by hand-editing `status:`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <wp-dir> hardened \
  --mode evidence --evidence <wp-dir>/reharden/<date>-<slug>.md --reason "<why>"
```

A bare `--reason` is refused on this edge; the evidence file follows
`references/templates/reharden-evidence.md`. Then re-run G2-G4.

## YAML goal strings: escape, then validate strict (G3/G4, cut-C9)

A fix edit to a quoted YAML goal string (`goal.outcome`, a behavior's
`given`/`when`/`then`, `verification.command`) escapes every embedded
double quote (`\"`) or switches the scalar to single quotes, and is
re-validated before the next gate:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-validate.sh" --strict --feature <feature> --show <PLANS_ROOT>
```

An unescaped quote truncates the scalar silently; a strict validate catches it.

## Route re-run before auto-advance (cut-C10)

A harden edit can change the signals `scripts/goalforge-route.sh` reads (scope
bullets, open questions, path tokens). Before the autonomous
`hardened -> ready` advance (`--mode auto`), re-run the classifier on the
feature overview and consume its JSON as typed DATA:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-route.sh" <PLANS_ROOT>/<feature>/overview.md
```

A verdict that moved from `fast` to `standard` (or a `borderline`) blocks the
auto-advance and becomes a human touchpoint (C7).

## Probe the stop rule without writing (cut-C8)

`goalforge-harden-stop.sh <wp-dir> --check` returns the same verdict and exit
code as a plain run and writes nothing (no findings.md line, no
`harden.parked` or `harden.warn` row). Use it to ask "would this park?";
the plain run is the one that records the park.
