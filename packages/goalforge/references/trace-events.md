# Trace-Event Schema — goalforge trace substrate (wp-14)

The versioned, append-only trace-event contract for goalforge. This is the
single schema home: a human-readable spec plus a machine-checkable JSON Schema
**embedded** as the first fenced ` ```json ` block below (there is NO separate
`.schema.json` file). Consumers — goalforge-viz, the wp-15 retrospective stage,
and wp-12 workflow-authoring — read `plans/<feature>/trace-events.jsonl` against
this contract without scraping markdown.

## Artifact & write model

- **Artifact:** `plans/<feature>/trace-events.jsonl` — one JSON object per line,
  UTF-8, LF-terminated. Generated/appended only.
- **Single writer:** every producer appends through the validating emitter
  (`goalforge-trace-emit`) — never a raw `echo`/redirect. A malformed emission is
  rejected (exit 2) with the log left **byte-unchanged**.
- **Append-only:** rows are never rewritten, compacted, or migrated in this WP.
  Schema evolution rides `schema_version`; a new schema version adds a row shape,
  it never rewrites emitted rows.
- **Emitter is the sole `seq` authority** on `--write`: any `seq` a caller or the
  derivation supplies is a provisional ledger-order ordinal; the emitter assigns
  the authoritative value from the **last line** of the log (not a full-file scan).
- **Concurrency:** read-max-`seq` + append is one RMW under the emitter's own
  `flock` on `plans/<feature>/trace-events.lock`; one `write()` per row. This lock
  is independent of `goalforge-transition.sh`'s `flock -9` on
  `.sdd-transitions.lock` — the transition emit call sits OUTSIDE that critical
  section (after `flock -u 9`) so the two locks never nest.
- **Fixtures guard:** `emit()` resolves the feature dir and rejects (exit 2,
  `goalforge-trace-emit: rejected:`) any path with a whole component named
  `fixtures`, before creating a dir, lock or log; there is no override. The match
  covers every component of the resolved absolute path, including directories
  above the repo, so a checkout under a directory named `fixtures` has every
  emit refused (by design, R13/R15).

## Envelope (every event)

| Field | Type | Required | Semantics |
|---|---|---|---|
| `seq` | integer ≥ 0 | yes | Strictly monotonic per feature log; emitter-assigned; enables O(1) since-offset tail reads. |
| `ts` | string (RFC3339 UTC, `…Z`) | yes | Emission timestamp. |
| `type` | string (enum, see below) | yes | Event type discriminator. |
| `schema_version` | integer ≥ 1 | yes | Row-level schema version. A consumer keys parsing off this; a bump marks that new types may appear (branches are flat, see the embedded schema), never rewrites old rows. |

### Monotonic-`seq` rules

- `seq` starts at `0` for the first row of a feature log and increments by exactly
  the emitter's assignment order. Consumers MUST NOT assume `seq` equals the line
  index across a derive+live-emit cutover, only that it is strictly increasing.
- **Torn-tail read contract:** consumers skip an unparseable *trailing* line.
  Because the emitter issues one atomic append per row, at most the last line can
  be torn; all prior lines are complete.

### Attribution fields (reused verbatim from the attribution stamp)

Status/commit/gate events carry the attribution stamp exactly as
`goalforge-transition.sh` writes it into `.sdd-transitions.jsonl` — **no parallel
naming**:

| Field | Type | Semantics |
|---|---|---|
| `actor` | string | Who/what drove the transition (e.g. `goalforge-harden`, `auto`). |
| `mode` | string (`human`\|`auto`\|`evidence`) | Human-gated, autonomous, or evidence-gated (`evidence` = the re-harden `ready→hardened` revert, `--mode evidence`). Kept alongside `override` so a gate-rejected-vs-forced transition stays distinguishable. |
| `override` | boolean | `--override` was used (forced past a gate). |
| `session` | string | Origin session id (`unknown` on degrade). |
| `model` | string | Driving model (`unknown` on degrade). |
| `provider` | string | Model provider (`unknown` on degrade). |
| `agent` | string | Dispatched agent id, or `""`. |
| `decision_ref` | string | Pointer to the decision record (e.g. `findings.md`), or `""`. |

Degrade-not-block: any attribution lookup failure resolves to `"unknown"`/`""`;
it never blocks the emit, and the emitter warns to stderr + exits 0 on emission
failure so it never blocks the underlying chain operation.

## Event types

All are schema-defined here (single schema home); the branch count is pinned
once, in `evals/trace-substrate/run.sh` by the assertion
`assert len(s.get("oneOf", [])) == N, "expected N schema branches"`, and not
restated as a number in this prose. `harden.warn` is
added by wp-03 (producer: `goalforge-harden-stop.sh`, exit 0). Producer coverage
this WP: `wp.status_changed`, `feature.status_changed`, `commit.linked`,
`gate.result` have live producers (transition wiring + legacy derivation).
`issue.recorded`'s producer is wp-15. `dispatch.launched` gains a producer
this WP (`goalforge-pick-agent.py`, C6/T20); `dispatch.completed` and
`finding.recorded` gain theirs too (`execute/SKILL.md` §3 and §5 — see
`finding.recorded` below, which requires `wp`). `task.status_changed` is
**schema-only** this lap (no producer and no ledger derivation source) —
consumers treat that stream as **best-effort-empty** (D-OQ1).
`reharden.proposed`/`reharden.accepted` are added by the prototype-native
re-harden edge (this feature): their designated producer is the re-harden
transition (`goalforge-transition.sh` on the evidence-gated `ready→hardened`
edge), described here per the pinned contract even where that producer lands in a
sibling task — they are NOT schema-only.

Six event types are added by wp-01 (C6/D13): `gate.disabled` (producer:
`goalforge-gate-budget.sh`, T19), `harden.parked`/`harden.round` (producer:
`goalforge-harden-stop.sh`, T14), `wp.verified` (producer: `verify/SKILL.md`
Gate C completion, T18), `second_opinion.ok`/`second_opinion.skipped`
(producer: `verify/SKILL.md` Gate C second-opinion slot, T18).
`second_opinion.invalid` is added by wp-15 (C6) alongside them, same producer,
for a leaf reply with no usable verdict. `gate.result`
gains a `warn` value on its existing `result` enum this WP
(`pass`\|`fail`\|`warn`) — no new field, no schema-shape change; `wp`/`gate`/
`result` stay all-required, unchanged from the pre-wp-01 contract. `warn` is
non-blocking (never counted toward the C4 self-disable budget); `fail` is the
strike `goalforge-gate-budget.sh` (T19) counts.

`stage.report` is added by wp-07 (C6/C7): the one machine-readable human-facing
report, emitted once per C7 touchpoint. Producer:
`scripts/goalforge-stage-report.sh`, called from `capture`, `spec`, `harden`,
`execute` and `verify`. A stage exit with NO human touchpoint (`decompose`,
`run`) carries no report obligation (wp-07 OQ3, user 2026-09-13).

Five event types are added with `schema_version` 2 by goalforge-working-agreement
wp-01 (its spec C2, C4, C5, C6): `alignment.approved`, `decision.recorded`,
`come_back.raised`, `review.depth`, `review.depth_reset`. They are schema-only
in that WP; their producers land in later WPs of the same feature.

### `wp.status_changed`

A work-package status transition. Envelope + attribution, plus:

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP id (e.g. `wp-14-trace-substrate`). |
| `task` | string | no | Task id if the transition is task-scoped (usually absent at WP level). |
| `from` | string | yes | Prior status. |
| `to` | string | yes | New status. |
| `reason` | string | no | Free-text rationale (reverse edges require it upstream). |
| `commit` | string | no | Full 40-char commit sha at transition time. |

### `feature.status_changed`

A **feature-level** status transition (9th event type; added at harden
2026-07-19). Identical shape to `wp.status_changed`, but the `wp` field carries
the **feature** id. Distinct type because the legacy `.sdd-transitions.jsonl`
ledger **interleaves** WP-level and feature-level rows in one file, so lossless
derivation (task-04) requires a distinct feature-level event.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | Feature id (the feature dir basename). |
| `from` | string | yes | Prior feature status. |
| `to` | string | yes | New feature status. |
| `reason` | string | no | Rationale. |
| `commit` | string | no | Full 40-char commit sha. |

### `task.status_changed`

A task-level status transition. **Schema-only** this WP — no live producer and no
ledger derivation source (the ledger is WP/feature-level only, D-OQ1). Same shape
as `wp.status_changed` with `task` required.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | Parent WP id. |
| `task` | string | yes | Task id. |
| `from` | string | yes | Prior status. |
| `to` | string | yes | New status. |
| `reason` | string | no | Rationale. |

### `commit.linked`

A first-class emitted edge linking a commit to a WP — never a scraped git join.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP the commit belongs to. |
| `commit` | string | yes | Short (or full) commit hash. |
| `task` | string | no | Task the commit backfills, if known. |
| `repo` | string | no | Repository the sha belongs to: the basename of its main work tree (from `git rev-parse --path-format=absolute --git-common-dir`), so a linked worktree records its main repository's name; never a path or a remote URL. `goalforge-transition.sh` writes `commit.linked` only on the WP edge into `implemented` and always sets it there; other emitters may omit it. |

Plus attribution fields (as above).

### `gate.result`

A machine-readable gate outcome (verification/review/hash gate, etc.). This is
the ticket-74 firing counter: every retained gate emits through this type, and
`goalforge-gate-budget.sh` (T19) reads it as the sole source of truth for a
gate's fire count — never the hook's own state.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP the gate ran against. |
| `gate` | string | yes | Gate name (e.g. `ready-hash`, `verify`, `open-questions`). The verify gates write exactly `A`, `B`, `C`; the transition's verified gate reads only those names with `result: pass` and `seq` after the newest `wp.status_changed -> implemented` row. |
| `result` | string (`pass`\|`fail`\|`warn`) | yes | Outcome. `fail` is the noise-budget signal: `goalforge-gate-budget.sh` (T19) counts a `fail` row for a gate as one of its two self-disable strikes (C4). `warn` runs the gate's warning branch (the row is informational, never counted toward self-disable). |
| `reason` | string | no | Detail. |

Plus attribution fields. A gate-FAIL (rejected transition) writes NO ledger row,
so `gate.result` is only recoverable via the live emitter — one of the reasons
the emitter must exist regardless of derivation (D-OQ3).

### `gate.disabled`

The ticket-74 / C4 self-disable record: a gate whose `gate.result` has fired
`result: fail` twice in one session with no `commit.linked` row after them is
skipped for the rest of the session, and this row is written instead of a third
firing. Producer: `goalforge-gate-budget.sh` (T19), called by any dispatcher
before invoking a budget-gated gate. Session-local only — the row persists in
the trace as the audit record, but re-arming is the commit that fixes the gate
(D9), not a persisted disable flag.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `gate` | string | yes | The disabled gate's name (matches `gate.result.gate`). |
| `wp` | string | no | WP in scope when the budget tripped, if known. |
| `reason` | string | no | Free text, e.g. `"2 fail results, no commit"`. |
| `session` | string | no | The session the budget is scoped to (see T19 session-id fallback). |

Plus attribution fields.

### `harden.parked`

A harden round that breached the C4 stop rule (the 2-round cap, or a
configured token ceiling: `SDD_HARDEN_TOKEN_CEILING` / `harden.token_ceiling`)
and parked to a human. Producer: `goalforge-harden-stop.sh` (T14),
exit code 3 — the shape below is exactly what that script's header documents
it emits (`{type, wp, reason, rounds}`, best-effort; a rejected/unavailable
emit never changes the exit code).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP whose harden loop parked. |
| `reason` | string | yes | `round-cap` (the 2-round cap tripped; wins when both hold) or `token-ceiling` (a configured hard ceiling tripped). The findings.md line reads `harden: ceiling-breached, rounds=<N>, reason: <value>`. Older rows may carry `"ceiling-breached"`. |
| `rounds` | integer | yes | Rounds completed at park time (max 2). |

Plus attribution fields.

### `harden.warn`

A harden round whose token spend crossed the SOFT threshold without parking
(wp-03/C4: with `SDD_HARDEN_TOKEN_CEILING` unset and `dispatch.yaml`
`harden.token_ceiling: null`, tokens are a sensor, not a gate — the round cap
stays the only default hard park). Producer: `goalforge-harden-stop.sh`, exit
code **0** (WARN and continue). At most one row per WP since its last
honoured `harden.reset` (C2 warn-once); the stderr line carries
`total=<n> band=<threshold> tier=<single|panel>`.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP whose harden loop crossed the soft threshold. |
| `reason` | string | yes | e.g. `"tokens-above-soft-threshold"`. |
| `tokens` | integer | yes | Tokens spent across the WP's harden rounds. |
| `threshold` | integer | yes | The soft band crossed: 275000 single-pass, 1150000 panel, per-WP total since the last honoured reset (R120, measured). |
| `tier` | string | no | `single` or `panel` — the band the WP's severity/register selected. |

Plus attribution fields.

### `harden.round`

One harden review round's token/round counters, recorded regardless of
outcome (pass or park) — the substrate `goalforge-harden-stop.sh` (T14) reads
to enforce the C4 ceiling and that `goalforge-rollup.sh` sums for a WP's
harden cost.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP under harden review. |
| `round` | integer | yes | Round number (1 or 2 — round 2 is diff-only per C4). |
| `tokens` | integer | yes | Tokens spent in this round. |

Plus attribution fields.

### `harden.reset`

A parked harden loop re-entered on a recorded human ruling (wp-14). Makes
`goalforge-harden-stop.sh` count rounds and tokens only from this row forward
for the WP. Producer: `goalforge-harden-stop.sh --reset` — fail-closed, unlike
`harden.parked`/`harden.warn`: the script requires a post-emit read-back of
this row before exiting 0 (`goalforge-trace-emit` is degrade-not-block, so its
exit code alone cannot signal admission). Admission is three conjunctive
conditions: the `decision_ref` file's text carries `answered_by: human` and the
verbatim `reason` locator; its mtime is strictly newer than the last
`harden.parked` row's `ts`; and the WP is currently parked (that park row is
later than the WP's last `harden.reset` row) — so one ruling admits exactly one
re-entry.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP whose harden loop is re-entered. |
| `reason` | string | yes | Locator/text of the human ruling granting re-entry. |
| `rounds_cleared` | integer | yes | Rounds completed at the park this reset clears (audit value). |
| `decision_ref` | string | yes | Path to the recorded human ruling, as given on the command line. Required on this event type (it is optional everywhere else): the row is only meaningful if it names the record the re-entry was granted from. |

Plus attribution fields.

### `wp.verified`

A WP's verify pass completed (Gates A/B/C green, or the register/severity
path that substitutes for Gate C's second opinion). Producer: `verify/SKILL.md`
(T18). This is the row `goalforge-rollup.sh`'s shipping-metric line ("WPs
verified this session: N") counts.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP that verified. |
| `reason` | string | no | Detail (e.g. which gates ran). |

Plus attribution fields.

### `second_opinion.ok`

Gate C's second-opinion slot (`verify/SKILL.md`, T18) ran an external model
review and it returned a usable verdict.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | no | WP under review, if known. |
| `provider` | string | no | Second-opinion provider (e.g. `ollama`). |
| `model` | string | no | Second-opinion model id. |
| `reason` | string | no | Detail (a truncated excerpt of the leaf result). |
| `decision_ref` | string | no | Path to the persisted full leaf output JSON, relative to the feature dir (e.g. `second-opinions/wp-01-example-20260924T091000-4211.json`), or `""`. |

Plus attribution fields.

### `second_opinion.invalid`

Gate C's second-opinion slot ran an external model review, but the leaf's
`result` text was not a usable verdict — no `status` of `success`/`partial`
with a non-empty `summary`, and no non-empty `verdict` string, in either the
raw text or a fenced ```json block. A `status` of `failed` (the provider's
own task-completion enum, not an opinion) counts as non-verdict too. Fires on
the exit-0 leaf call and on the exit-4 budget-overspend leaf call alike; never
fires when the leaf never returns (that stays `second_opinion.skipped`).
Consumers treat it like a skip: no usable opinion, no disagreement escalation.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | no | WP under review, if known. |
| `provider` | string | no | Second-opinion provider. |
| `model` | string | no | Second-opinion model id. |
| `reason` | string | no | Detail (a truncated excerpt of the leaf result, plus `non-verdict-result`). |
| `decision_ref` | string | no | Path to the persisted full leaf output JSON, relative to the feature dir, or `""`. |

Plus attribution fields.

### `second_opinion.skipped`

Gate C's second-opinion slot was legally skipped — no `agent-dispatch`/ollama
`headless_dispatch` available. Legal in wp-01 (no shipping-gate blast radius
from a skip); consumers must not treat a skip as a failure.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | no | WP under review, if known. |
| `provider` | string | no | Provider that was unavailable, if known. |
| `model` | string | no | Model that would have run, if known. |
| `reason` | string | no | Why it was skipped (e.g. `"headless_dispatch not present"`). |
| `leaf_reason` | string | no | The leaf's own failure reason (`.codex.reason` of its output envelope, e.g. `model_not_found`, `credential_store_missing`), present only on a `leaf-exit-N` skip where the leaf reported one. Additive. `reason` also carries it as `; leaf-reason: <x>`. |

Plus attribution fields.

### `finding.recorded`

A structured review/verify finding. Gains a producer this WP: `execute/SKILL.md`
§5 emits it on every stop except "goal met", alongside the `<wp>/findings.md`
append. `wp` is required. `severity`, `summary` and `category` are a projection of
`finding-contract.md` (`summary` ← `what`, `category` ← `analysis_kind`).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP the finding belongs to. |
| `severity` | string | no | e.g. `CRITICAL`\|`HIGH`\|`MEDIUM`\|`LOW`. |
| `summary` | string | no | One-line finding statement. |
| `category` | string | no | Finding category slug. |

### `dispatch.launched`

A subagent/workflow dispatch start. Gains a producer this WP:
`goalforge-pick-agent.py --emit-dispatch` (T19/C6) prints this event's payload
to stdout after resolving specialist/model/effort — the CALLER (execute/verify
dispatcher) pipes it through `goalforge-trace-emit`; `goalforge-pick-agent.py`
itself never writes to the trace (it has no `--feature-dir`, matching its
existing pure/offline contract).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | no | WP the dispatch serves, if known. |
| `model` | string | no | Dispatched model. |
| `provider` | string | no | Provider. |
| `agent` | string | no | Agent id. |
| `effort` | string | no | Effort tier. |
| `task` | string | no | Task the dispatch serves. |

### `dispatch.completed`

A dispatch completion. Gains a producer this WP: `execute/SKILL.md` §3 emits
it on return from the dispatched agent/batch.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | no | WP the dispatch served. |
| `agent` | string | no | Agent id. |
| `outcome` | string | no | e.g. `success`\|`failure`\|`parked`. |
| `exit_code` | integer | no | Process exit code, if applicable. |
| `tokens` | integer | **yes** | Tokens the dispatch spent (wp-03/C4 sizing sensor; `goalforge-rollup.sh` WARNs above `rollup.token_warn`). |
| `tool_uses` | integer | **yes** | Tool calls the dispatch made (wp-03 sizing sensor). |

### `issue.recorded`

An issue/bottleneck event. Schema-owned HERE (single schema home); its capture
helper and kind-vocabulary semantics are **wp-15's** (consumer side of the pinned
contract).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `kind` | string | yes | Issue kind (vocabulary owned by wp-15). |
| `summary` | string | no | One-line description. |
| `wp` | string | no | WP the issue attaches to, if any. |

### `reharden.proposed`

A proposal to re-open a `ready` WP back to `hardened` for goal re-development,
carrying the typed evidence that triggered it. Emitted when a stage proposes the
evidence-gated `ready→hardened` revert (see `references/state-machine.md`
§Policy — Evidence-gated revert exception). Producer: the re-harden transition
(`goalforge-transition.sh` on the `--mode evidence` `ready→hardened` edge).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP proposed for re-harden. |
| `evidence` | string | yes | Path to the re-harden evidence file (`plans/<feature>/<wp>/reharden/<YYYY-MM-DD>-<slug>.md`). |
| `kind` | string | no | Evidence kind — the SAME value as the evidence file's frontmatter `kind` (`prototype-findings`\|`execution-learning`\|`issue`); distinct vocabulary from `issue.recorded`'s `kind`. |
| `locator` | string | no | Evidence locator (path-or-url) — mirrors the evidence file's `locator`. |
| `summary` | string | no | One-line evidence summary — mirrors the evidence file's `summary`. |

Plus attribution fields (as above), with `mode: evidence` on the re-harden revert.

### `reharden.accepted`

The acceptance record for a proposed re-harden: emitted when the evidence-gated
`ready→hardened` revert is written (the WP moves back to `hardened`). Same
payload shape as `reharden.proposed`, pointing at the same evidence file.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP reverted to `hardened`. |
| `evidence` | string | yes | Path to the re-harden evidence file (as in `reharden.proposed`). |
| `kind` | string | no | Evidence kind — same value as the evidence file's frontmatter `kind`. |
| `locator` | string | no | Evidence locator (path-or-url) — mirrors the evidence file's `locator`. |
| `summary` | string | no | One-line evidence summary — mirrors the evidence file's `summary`. |

Plus attribution fields (as above), with `mode: evidence`.

### `stage.report`

The human-facing stage report (spec.md C6/C7, wp-07). Exactly one row per C7
touchpoint, appended never rewritten. The row carries the report PAYLOAD
inline; the payload's standalone contract — the only seam goalforge-viz
consumes (ticket-76) — is `references/schema/stage-report.schema.json`, and the
branch below agrees with it **field for field** on the payload (wp-07 b5).
Rendered to the human through `references/templates/stage-report.md`; that
template is the sole human format, never a second one.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `stage` | string (`capture`\|`spec`\|`harden`\|`execute`\|`verify`) | yes | The touchpoint-owning stage. |
| `wp` | string | yes | WP id, or the feature id for a feature-level touchpoint. |
| `reader` | string (`^[a-z0-9][a-z0-9._-]*$`) | yes | Reader slug per C8. The pattern admits no `@` — the full email is never stored. |
| `changed` | array of `{text, ref}` | yes | What this stage changed since the reader last saw it. |
| `issues` | array of `{id?, text, ref, evidence?, options?, recommended?, owner}` | yes | One entry per thing the reader must decide or know. `owner` is `human`\|`agent`; `options` (when present) holds at least two `{label, pro, con}`. Zero issues is legal. |
| `next_gate` | object `{ask, ref}` | yes | The ask. Never collapsed by the overflow rule, never suppressed by `assumed_known` (OQ1). |
| `assumed_known` | array of string | no | Ids the reader profile marks seen; named, body omitted. |

Every `ref` is `<path>:<line>` or `<path>#<heading>`
(`^[^\s:]+(:[0-9]+|#[^\s].*)$`), never a paraphrase.

Plus attribution fields (as above).

### `alignment.approved`

The human's approval of a feature's `alignment.md` (working-agreement spec C2).
The approval lives only in this row, never in the file, so hashing is not
circular; a later row supersedes an earlier one and the newest row's `sha256`
is the one checked. Producer: `goalforge-alignment.sh approve` (a later WP of
goalforge-working-agreement).

| Field | Type | Required | Semantics |
|---|---|---|---|
| `feature` | string | yes | Feature id the alignment belongs to. |
| `sha256` | string (`^[0-9a-f]{64}$`) | yes | sha256 of `alignment.md` at approval. |
| `alignment_version` | integer ≥ 1 | yes | Version of the alignment record format. |
| `covers` | array of string (`hardened->ready`) | yes | Gates the granted room covers. |
| `reply` | string | yes | The human's verbatim approving reply. |
| `session` | string | yes | Session id the approval was given in. |

### `decision.recorded`

A decision the agent took alone (working-agreement spec C6), delivered in the
done report. An `approach-switch` row is written when the agent abandons an
approach after a failure. Producer: `goalforge-decision.sh record` only.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string \| null | yes | WP the decision belongs to; `null` for a feature-level decision. |
| `kind` | string (`choice`\|`assumption`\|`approach-switch`\|`scope`) | yes | Decision kind. |
| `what` | string | yes | What was decided. |
| `why` | string | yes | Why. |
| `reversible` | boolean | yes | Whether the decision is a two-way door. |
| `session` | string | yes | Session id. |

### `come_back.raised`

One of the seven come-backs (working-agreement spec C4): the only points where
a run under an approved alignment returns to the human.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string \| null | yes | WP that raised it; `null` for a feature-level come-back. |
| `kind` | string (`boundary`\|`goal-change`\|`stuck`\|`done`\|`hard-to-reverse`\|`taste`\|`new-dependency`) | yes | Come-back id (C4); no other value is legal. |
| `summary` | string | yes | One-line description. |
| `report_ref` | string | yes | Repo-relative path to the report or handoff. |

### `review.depth`

The gate B review depth chosen by `goalforge-review-depth.sh` (working-agreement
spec C5), with the signals it was chosen from.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `wp` | string | yes | WP reviewed. |
| `depth` | string (`light`\|`full`) | yes | Chosen depth. |
| `signals` | object `{protected_checks, mutation, risk, revert}` | yes | `protected_checks`: `ok`\|`touched`\|`absent`; `mutation`: number (score) or string (e.g. `absent`); `risk`: string; `revert`: `armed`\|`tripped`. All four required, no others. |

### `review.depth_reset`

An attended reset of a tripped review-depth revert trigger (working-agreement
spec C5): after it, `goalforge-review-depth.sh` chooses depth from signals again.

| Field | Type | Required | Semantics |
|---|---|---|---|
| `reply` | string | yes | The human's verbatim reset reply. |
| `session` | string | yes | Session id. |

## Legacy `.sdd-transitions.jsonl` derivation cross-check (task-04)

The legacy ledger row shape (from `goalforge-transition.sh` `do_write`) is:

```text
{ts, wp, from, to, reason, actor, override, commit, mode, session, model, provider, agent, decision_ref}
```

Every one of these field names maps **verbatim** into the trace envelope +
attribution + status-event fields above — the derivation is a lossless read-only
projection (no field renames). Mapping:

| Ledger field | Trace field | Notes |
|---|---|---|
| `ts` | `ts` | verbatim |
| `wp` | `wp` | WP id for WP rows; feature id for feature rows |
| `from` | `from` | verbatim |
| `to` | `to` | verbatim |
| `reason` | `reason` | verbatim |
| `actor` | `actor` | verbatim |
| `override` | `override` | verbatim (boolean) |
| `commit` | `commit` | verbatim |
| `mode` | `mode` | verbatim |
| `session` | `session` | verbatim |
| `model` | `model` | verbatim |
| `provider` | `provider` | verbatim |
| `agent` | `agent` | verbatim |
| `decision_ref` | `decision_ref` | verbatim |
| — | `seq` | emitter-assigned (derivation feeds rows THROUGH the emitter in ledger order; never self-assigns) |
| — | `type` | derived by row classification (below) |
| — | `schema_version` | stamped by the emitter |

**Row classification (WP-level vs feature-level).** The ledger has NO
discriminator field: both WP and feature rows share the shape above. A row is:

- a **`feature.status_changed`** source when its `wp` value is the **feature dir
  basename** itself (a feature transition targets its own dir, so `WP_NAME =
  basename(FEATURE_DIR)`), i.e. the `wp` value names a feature, not a child WP;
- a **`wp.status_changed`** source otherwise (the `wp` value names a child WP dir
  under the feature).

The ledger interleaves both, so task-04 MUST enumerate feature rows explicitly
and classify per-row — a single-type derivation would be lossy.

**No task-level source.** The ledger has NO task-level rows, so
`task.status_changed` has no derivation source (schema-only, D-OQ1). Task-04
fabricates no task-level rows.

**Cutover contract (D-OQ3, dual-emit ON).** Derivation covers ONLY pre-emitter
rows behind a recorded flag-day boundary; the live emitter is always present.
Derivation feeds rows through the emitter **in ledger order** so the emitter
remains the single `seq` authority — it never self-assigns `seq`. Eval case (g)
proves derive + live-emit on one workspace yields no duplicate and no mis-ordered
`seq` rows.

## Letter → eval-case-name mapping (for `evals/trace-substrate/run.sh`)

| Letter | Case name | What it proves |
|---|---|---|
| (a) | `emit-valid-reject` | Emitter appends a schema-valid typed event; an unknown type or missing required field is rejected exit 2, log byte-unchanged. |
| (b) | `seq-monotonic-append-only` | `seq` is strictly monotonic across appends; existing bytes are never rewritten. |
| (c) | `derive-deterministic` | A legacy ledger fixture (WP- and feature-level rows only) derives into schema-conformant events; run twice → byte-identical. |
| (d) | `transition-integration` | A transition-script fixture emits `wp.status_changed`, `feature.status_changed`, and `commit.linked` rows that validate. |
| (e) | `schema-validates-all` | Every fixture event of every type validates against the JSON Schema embedded in this doc. |
| (f) | `self-test` | `run.sh --self-test` exits 0. |
| (g) | `combined-derive-live` | Derive + live-emit on one feature yields no duplicate and no mis-ordered `seq` rows (OQ3 cutover contract holds). |

## Embedded JSON Schema (draft-07)

The machine-checkable contract. This is the **first** ` ```json ` block in the
doc — the single schema home. Branches are flat: every `oneOf` branch is valid
under any `schema_version`, and validators never select a branch set by it.
A `schema_version` bump marks that a log may contain the types added with it
(version 2: `alignment.approved`, `decision.recorded`, `come_back.raised`,
`review.depth`, `review.depth_reset`); old rows are never rewritten, and a log
mixing version-1 and version-2 rows is legal (`goalforge-trace-derive` still
stamps version 1).

```json
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "$id": "https://goalforge/trace-events.schema.json",
  "title": "goalforge trace event",
  "type": "object",
  "required": ["seq", "ts", "type", "schema_version"],
  "properties": {
    "seq": { "type": "integer", "minimum": 0 },
    "ts": { "type": "string" },
    "type": {
      "type": "string",
      "enum": [
        "wp.status_changed",
        "feature.status_changed",
        "task.status_changed",
        "commit.linked",
        "gate.result",
        "finding.recorded",
        "dispatch.launched",
        "dispatch.completed",
        "issue.recorded",
        "reharden.proposed",
        "reharden.accepted",
        "gate.disabled",
        "harden.parked",
        "harden.warn",
        "harden.round",
        "harden.reset",
        "wp.verified",
        "second_opinion.ok",
        "second_opinion.skipped",
        "second_opinion.invalid",
        "stage.report",
        "alignment.approved",
        "decision.recorded",
        "come_back.raised",
        "review.depth",
        "review.depth_reset"
      ]
    },
    "schema_version": { "type": "integer", "minimum": 1 }
  },
  "oneOf": [
    {
      "properties": {
        "type": { "const": "wp.status_changed" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "task": { "type": "string" },
        "from": { "type": "string" },
        "to": { "type": "string" },
        "reason": { "type": "string" },
        "commit": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "from", "to"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "feature.status_changed" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "from": { "type": "string" },
        "to": { "type": "string" },
        "reason": { "type": "string" },
        "commit": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "from", "to"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "task.status_changed" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "task": { "type": "string" },
        "from": { "type": "string" },
        "to": { "type": "string" },
        "reason": { "type": "string" },
        "commit": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "task", "from", "to"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "commit.linked" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "commit": { "type": "string" },
        "task": { "type": "string" },
        "repo": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "commit"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "gate.result" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "gate": { "type": "string" },
        "result": { "type": "string", "enum": ["pass", "fail", "warn"] },
        "reason": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "gate", "result"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "gate.disabled" },
        "seq": {}, "ts": {}, "schema_version": {},
        "gate": { "type": "string" },
        "wp": { "type": "string" },
        "reason": { "type": "string" },
        "session": { "type": "string" },
        "actor": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "gate"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "harden.parked" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "rounds": { "type": "integer" },
        "reason": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "reason", "rounds"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "harden.warn" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "reason": { "type": "string" },
        "tokens": { "type": "integer" },
        "threshold": { "type": "integer" },
        "tier": { "type": "string", "enum": ["single", "panel"] },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "reason", "tokens", "threshold"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "harden.round" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "round": { "type": "integer" },
        "tokens": { "type": "integer" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "round", "tokens"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "harden.reset" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "reason": { "type": "string" },
        "rounds_cleared": { "type": "integer" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "reason", "rounds_cleared", "decision_ref"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "wp.verified" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "reason": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "second_opinion.ok" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "provider": { "type": "string" },
        "model": { "type": "string" },
        "reason": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "second_opinion.invalid" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "provider": { "type": "string" },
        "model": { "type": "string" },
        "reason": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "second_opinion.skipped" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "provider": { "type": "string" },
        "model": { "type": "string" },
        "reason": { "type": "string" },
        "leaf_reason": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "finding.recorded" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "severity": { "type": "string" },
        "summary": { "type": "string" },
        "category": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "dispatch.launched" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "effort": { "type": "string" },
        "task": { "type": "string" },
        "session": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "dispatch.completed" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "agent": { "type": "string" },
        "outcome": { "type": "string" },
        "exit_code": { "type": "integer" },
        "tokens": { "type": "integer" },
        "tool_uses": { "type": "integer" },
        "session": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "tokens", "tool_uses"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "issue.recorded" },
        "seq": {}, "ts": {}, "schema_version": {},
        "kind": { "type": "string" },
        "summary": { "type": "string" },
        "wp": { "type": "string" },
        "actor": { "type": "string" },
        "session": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "kind"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "reharden.proposed" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "evidence": { "type": "string" },
        "kind": { "type": "string" },
        "locator": { "type": "string" },
        "summary": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "evidence"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "reharden.accepted" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "evidence": { "type": "string" },
        "kind": { "type": "string" },
        "locator": { "type": "string" },
        "summary": { "type": "string" },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "override": { "type": "boolean" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "wp", "evidence"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "stage.report" },
        "seq": {}, "ts": {}, "schema_version": {},
        "stage": {
          "type": "string",
          "enum": ["capture", "spec", "harden", "execute", "verify"]
        },
        "wp": { "type": "string" },
        "reader": { "type": "string", "pattern": "^[a-z0-9][a-z0-9._-]*$" },
        "changed": {
          "type": "array",
          "items": {
            "type": "object",
            "required": ["text", "ref"],
            "additionalProperties": false,
            "properties": {
              "text": { "type": "string" },
              "ref": { "type": "string", "pattern": "^[^\\s:]+(:[0-9]+|#[^\\s].*)$" }
            }
          }
        },
        "issues": {
          "type": "array",
          "items": {
            "type": "object",
            "required": ["text", "ref", "owner"],
            "additionalProperties": false,
            "properties": {
              "id": { "type": "string" },
              "text": { "type": "string" },
              "ref": { "type": "string", "pattern": "^[^\\s:]+(:[0-9]+|#[^\\s].*)$" },
              "evidence": { "type": "string" },
              "options": {
                "type": "array",
                "minItems": 2,
                "items": {
                  "type": "object",
                  "required": ["label", "pro", "con"],
                  "additionalProperties": false,
                  "properties": {
                    "label": { "type": "string" },
                    "pro": { "type": "string" },
                    "con": { "type": "string" }
                  }
                }
              },
              "recommended": { "type": "string" },
              "owner": { "type": "string", "enum": ["human", "agent"] }
            }
          }
        },
        "next_gate": {
          "type": "object",
          "required": ["ask", "ref"],
          "additionalProperties": false,
          "properties": {
            "ask": { "type": "string" },
            "ref": { "type": "string", "pattern": "^[^\\s:]+(:[0-9]+|#[^\\s].*)$" }
          }
        },
        "assumed_known": { "type": "array", "items": { "type": "string" } },
        "actor": { "type": "string" },
        "mode": { "type": "string" },
        "session": { "type": "string" },
        "model": { "type": "string" },
        "provider": { "type": "string" },
        "agent": { "type": "string" },
        "decision_ref": { "type": "string" }
      },
      "required": ["type", "stage", "wp", "reader", "changed", "issues", "next_gate"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "alignment.approved" },
        "seq": {}, "ts": {}, "schema_version": {},
        "feature": { "type": "string" },
        "sha256": { "type": "string", "pattern": "^[0-9a-f]{64}$" },
        "alignment_version": { "type": "integer", "minimum": 1 },
        "covers": { "type": "array", "items": { "type": "string", "enum": ["hardened->ready"] } },
        "reply": { "type": "string" },
        "session": { "type": "string" }
      },
      "required": ["type", "feature", "sha256", "alignment_version", "covers", "reply", "session"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "decision.recorded" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": ["string", "null"] },
        "kind": { "type": "string", "enum": ["choice", "assumption", "approach-switch", "scope"] },
        "what": { "type": "string" },
        "why": { "type": "string" },
        "reversible": { "type": "boolean" },
        "session": { "type": "string" }
      },
      "required": ["type", "wp", "kind", "what", "why", "reversible", "session"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "come_back.raised" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": ["string", "null"] },
        "kind": {
          "type": "string",
          "enum": ["boundary", "goal-change", "stuck", "done", "hard-to-reverse", "taste", "new-dependency"]
        },
        "summary": { "type": "string" },
        "report_ref": { "type": "string" }
      },
      "required": ["type", "wp", "kind", "summary", "report_ref"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "review.depth" },
        "seq": {}, "ts": {}, "schema_version": {},
        "wp": { "type": "string" },
        "depth": { "type": "string", "enum": ["light", "full"] },
        "signals": {
          "type": "object",
          "required": ["protected_checks", "mutation", "risk", "revert"],
          "additionalProperties": false,
          "properties": {
            "protected_checks": { "type": "string", "enum": ["ok", "touched", "absent"] },
            "mutation": { "type": ["number", "string"] },
            "risk": { "type": "string" },
            "revert": { "type": "string", "enum": ["armed", "tripped"] }
          }
        }
      },
      "required": ["type", "wp", "depth", "signals"],
      "additionalProperties": false
    },
    {
      "properties": {
        "type": { "const": "review.depth_reset" },
        "seq": {}, "ts": {}, "schema_version": {},
        "reply": { "type": "string" },
        "session": { "type": "string" }
      },
      "required": ["type", "reply", "session"],
      "additionalProperties": false
    }
  ]
}
```

## Example rows (illustrative — not the schema)

```text
{"seq":0,"ts":"2026-07-19T09:00:00Z","type":"wp.status_changed","schema_version":1,"wp":"wp-14-trace-substrate","from":"spec","to":"hardened","reason":"OQs to zero","actor":"goalforge-harden","override":false,"commit":"016ac03","mode":"auto","session":"80ec009c","model":"opus","provider":"anthropic","agent":"","decision_ref":"findings.md"}
{"seq":1,"ts":"2026-07-19T09:05:00Z","type":"feature.status_changed","schema_version":1,"wp":"goalforge","from":"ready","to":"executing","reason":"execute lap","actor":"goalforge-execute","override":false,"commit":"016ac03","mode":"auto","session":"80ec009c","model":"opus","provider":"anthropic","agent":"","decision_ref":""}
{"seq":2,"ts":"2026-07-19T09:10:00Z","type":"commit.linked","schema_version":1,"wp":"wp-14-trace-substrate","commit":"deadbee","task":"task-01-event-schema","actor":"goalforge-execute","override":false,"session":"80ec009c","model":"opus","provider":"anthropic","agent":"","decision_ref":"","mode":"auto"}
{"seq":3,"ts":"2026-07-19T09:12:00Z","type":"gate.result","schema_version":1,"wp":"wp-14-trace-substrate","gate":"verify","result":"pass","reason":"all tasks verified","actor":"goalforge-verify","override":false,"session":"80ec009c","model":"opus","provider":"anthropic","agent":"","decision_ref":"","mode":"auto"}
{"seq":4,"ts":"2026-09-09T09:00:00Z","type":"gate.result","schema_version":1,"wp":"wp-01-slim-core","gate":"open-questions","result":"fail","reason":"2 unresolved open question(s)"}
{"seq":5,"ts":"2026-09-09T09:01:00Z","type":"gate.result","schema_version":1,"wp":"wp-01-slim-core","gate":"open-questions","result":"fail","reason":"2 unresolved open question(s)"}
{"seq":6,"ts":"2026-09-09T09:01:05Z","type":"gate.disabled","schema_version":1,"gate":"open-questions","reason":"2 fail results, no commit","session":"80ec009c"}
{"seq":7,"ts":"2026-09-09T09:10:00Z","type":"harden.round","schema_version":1,"wp":"wp-01-slim-core","round":1,"tokens":18000}
{"seq":8,"ts":"2026-09-09T09:20:00Z","type":"harden.parked","schema_version":1,"wp":"wp-01-slim-core","reason":"ceiling-breached","rounds":2}
{"seq":9,"ts":"2026-09-09T10:00:00Z","type":"dispatch.launched","schema_version":1,"wp":"wp-01-slim-core","task":"T19","agent":"implement","model":"sonnet","provider":"anthropic","effort":"medium"}
{"seq":10,"ts":"2026-09-09T11:00:00Z","type":"second_opinion.skipped","schema_version":1,"wp":"wp-01-slim-core","reason":"headless_dispatch not present"}
{"seq":11,"ts":"2026-09-09T11:05:00Z","type":"wp.verified","schema_version":1,"wp":"wp-01-slim-core","reason":"Gates A/B/C green"}
```
