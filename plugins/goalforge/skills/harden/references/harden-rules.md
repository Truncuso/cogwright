# goalforge-harden — I1 rules

Loaded from `harden/SKILL.md` (one pointer line in its Gotchas). Each rule
below is binding at the gate it names; none adds a gate. Come-back ids and
procedure: `${CLAUDE_PLUGIN_ROOT}/references/come-backs.md`.

## Goal-facet questions park (G2, cut-C6)

An agent respondent (`answered_by: agent`) may not defer or
narrow an open question whose answer changes a goal facet — `goal.outcome`
or `goal.verification`. Marking it `[deferred]`, or answering a narrower
question than the one asked, is a facet answer in disguise. Write that question
to `findings.md` and leave the bullet open; it parks harden (come-back: `goal-change`).
Same rule: `${CLAUDE_PLUGIN_ROOT}/references/harden-respondent.md`.

## Checks and removed tests (G2)

Before you accept `goal.verification`, read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md`
sections 2 and 5: which broken version would each check miss? When a checklist item deletes,
narrows, loosens or skips a test, read section 4 and write its record into `overview.md` now.

Such a record, or a new expected result for an existing test, counts only after `--mode human`, never
after `--mode room` or `--mode auto`. Unless the ratified spec already holds it, set
`human_required: "goal-change: removes <test>"` (or `changes <test>`), so that a human reads it. A record added after the move to `ready` does not count.
Commit the plan right after the move to `ready`, before execute starts: an approval that shares
its commit with a later ledger row of the package does not count either.

## Dispatch of the reviewer (G3)

The session that runs harden dispatches the one reviewer itself, with the Agent
tool. Never dispatch it from a workflow subagent or through headless `claude -p`.
State model and effort explicitly; do not rely on the default of the agent file.
Round 2 gets the same role, the delta since round 1 and the finding register.

## The human's answer at the round cap or token ceiling (G3)

Take the human's answer by the last step of the procedure in
`references/come-backs.md`. Apply it, and close each finding it settles with the line
that carries it out. Then go on with G4 and the `hardened -> ready` gate, without another
review round. Only a human who asks for another round gets one: `--reset` in
`harden/SKILL.md` G3. The script accepts a reset only after a `harden.parked` row,
so after a `--check` run the stop rule once without it first.

## Re-open a ready WP: `ready -> hardened` (cut-C7)

A WP already at `ready` that needs another harden pass (a goal edit, a new
BLOCK, a respec) is walked back through the single writer on the
evidence-gated edge, never by hand-editing `status:`:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-transition.sh" <wp-dir> hardened \
  --mode evidence --evidence <wp-dir>/reharden/<date>-<slug>.md --reason "<why>"
```

A bare `--reason` is refused on this edge; the evidence file follows
`references/templates/reharden-evidence.md`. Then harden continues at G2 by
`references/respec.md` §Re-entry.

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
bullets, open questions, path tokens). Before an autonomous
`hardened -> ready` advance (`--mode room` or `--mode auto`), re-run the classifier on the
feature overview and consume its JSON as typed DATA:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-route.sh" <PLANS_ROOT>/<feature>/overview.md
```

Only a verdict that moved from `fast` to `standard` blocks both of these doors:
stop and report the new verdict (come-back: `goal-change`). `spec.md` in the feature
directory shows which route the feature is on:

- **With a `spec.md`** the feature is already on the standard route. A `standard` or `borderline` verdict is no move and blocks nothing.
- **Without a `spec.md`** the feature is on the fast route. A `standard` verdict is a move, and so is a `borderline` one.

## Probe the stop rule without writing (cut-C8)

`goalforge-harden-stop.sh <wp-dir> --check` returns the same verdict and exit
code as a plain run and writes nothing (no findings.md line, no
`harden.parked` or `harden.warn` row). The plain run is the one that writes
them. A re-entry always asks with `--check` first (`references/respec.md` §Re-entry).
