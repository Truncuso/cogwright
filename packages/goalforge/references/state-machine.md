# WP status state machine — legal transition edges

Single source of truth for which WP `status:` transitions are legal, which
require a `--reason`, and which are human-gated. Consumed by
`scripts/goalforge-transition.sh` (the write mechanism) and
`hooks/goalforge-transition-guard.sh` (the advisory guard). Machine-parseable: the
`## Edges` table uses `|` as the stable delimiter; a row exists **iff** the edge
is legal.

## Policy (FREE-REVERSE)

WP states are linearly ordered (C2, wp-01 T6/T10 — a WP is born `spec`, there
is no WP-level `draft`; `implemented`/`abandoned` are new):

| state | order |
|---|---|
| spec | 0 |
| hardened | 1 |
| ready | 2 |
| executing | 3 |
| implemented | 4 |
| verified | 5 |

A schema-5 WP still carrying the legacy `draft` status is read-only
compatible: it sorts before `spec` (order -1) for any script that must order
it, but no goalforge script writes `draft` to a WP going forward. Its one
exit is the forward edge `draft -> spec` (human ruling 2026-09-27), which
lifts a legacy WP onto the current chain; every other edge out of `draft`
is illegal.

- **Forward** edge (`order(to) > order(from)`): legal, `reason_required: no`.
- **Reverse** edge (`order(to) < order(from)`, e.g. `verified→spec`,
  `ready→spec`): legal, `reason_required: yes`. Every
  later→earlier edge is sanctioned — the `goalforge-validate.sh` integrity invariants
  and the WP monotonicity check are the guardrails, not a hand-curated
  reverse subset.
- **Human-gated**: `hardened→ready` (WP gate) carries `human_gated: yes`. The
  calling skill obtains the human approval when no other door opens; at `schema_version >= 6`
  `goalforge-transition.sh` enforces the gate: it refuses `hardened→ready`, and
  the table-ungated `spec→ready`, unless `--mode human` is passed, it finds the
  auto-advance predicate below true (`--mode auto`), or room below covers the WP
  (`--mode room`, `hardened→ready` only). A refusal is exit 2, stderr
  `human gate refused:` or `room refused:`.
  `--override` does not lift the refusal. Schema 5 and unversioned WPs are
  exempt. `human_gated` does not change edge legality or `reason_required`.
- **`human_required:`.** Any set `human_required:` holds the gate under
  `--mode room` and `--mode auto`; only `--mode human` moves that WP (C7).
  Unset is absent, empty or `null`. Every other value is set: any text,
  `false`, a number, a list or a mapping. At `schema_version >= 6`
  `goalforge-transition.sh` enforces this rule; below 6 the agent checks it
  (`harden/SKILL.md`).
- **Open `stuck`.** While a `stuck` come-back of the WP is open
  (`goalforge-stuck.sh --open` exits 3), `hardened→ready` and `spec→ready` are
  refused under `--mode room` and `--mode auto` with exit 2 and the clause
  `open stuck`. This holds at every `schema_version`. A trace log that cannot be
  read refuses too; without a trace log no `stuck` is open. `--mode human` moves
  the WP, and `--override` does not lift the refusal. A walk-back to `ready` from a
  later status leaves the `stuck` open and is not refused.
- **Room (WP `hardened→ready` only, `--mode room`).** At `schema_version >= 6`
  `goalforge-transition.sh` passes `hardened→ready --mode room` without human
  approval iff all hold: the feature's `alignment.md` sha256 equals the newest
  `alignment.approved` row (written only by `goalforge-alignment.sh approve`);
  its `room.covers` holds `hardened->ready`; on `register: production` (absent
  reads as production) `severity` is `LOW` or `MEDIUM`; `task_type ≠ migration`;
  and `human_required:` is unset. Only rows carrying `feature`, `covers`,
  `reply` and a 64-hex `sha256` count as approvals. A non-string `task_type`,
  `severity` or `register` is unreadable input. The ledger row carries `mode: room`
  and `room_ref: alignment.md@<first 12 of the approved sha256>`. Any other
  case exits 2 with stderr `room refused: <clause>` (`edge`, `schema`, `no
  approved alignment`, `alignment.md changed since approval`, `room`,
  `severity`, `task_type`, `human_required`, `open stuck`), failing closed on unreadable
  inputs; `--override` never lifts it. `--mode` itself must be one of
  `human`, `auto`, `evidence`, `room` (exit 2 otherwise).
- **ready_commit.** Every `-> ready` ledger row carries `ready_commit` (the
  HEAD of `--code-root`) when `--code-root` names a git work tree; without
  `--code-root` the key is absent, and a `--code-root` that is not a git work
  tree refuses the move (exit 2) before the write.
- **Signal-scoped auto-advance exception (WP `hardened→ready` and `spec→ready`).**
  The calling skill may advance a WP to `ready` WITHOUT human approval **iff**
  all hold: `severity` is `LOW` or `MEDIUM` (absent or any other value keeps
  the gate), `human_required:` is unset (absent, empty or `null`), and — where
  a `task_type` is declared — `task_type ≠ migration`. The transition MUST be
  written with `--mode auto` and a `--reason` naming the rule + signal
  evidence — the ledger row is the audit record. At `schema_version >= 6` the
  script re-checks this predicate from the WP frontmatter on `hardened→ready
  --mode auto` and on `spec→ready --mode auto`, and refuses a failed one with
  exit 2, naming the failing clause (`severity`, `human_required` or
  `task_type`). Frontmatter that is no YAML fails the `human_required` clause.
  So does a top-level key that occurs twice; room refuses it as unreadable input.
  HIGH/CRITICAL severity, a set `human_required:`, or a
  migration `task_type` keeps the human gate.
  *(Deliberate guardrail change — ADR: adaptive-chain-routing; narrowed at
  wp-01 T6 with the complexity-route removal.)*
- **Ready-row gate.** At `schema_version >= 6` a WP move to `executing`,
  `implemented` or `verified`, from any status, needs a `-> ready` ledger row
  later in the ledger than its latest move into `spec` or `hardened`;
  `goalforge-transition.sh` refuses the move otherwise (exit 2, stderr
  `<to> refused:`), and `--override` does not lift it. The
  `spec|hardened → executing|implemented|verified` table rows stay legal; this
  gate, not the table, keeps a WP from skipping the human gate.
- **Verified gate.** At `schema_version >= 6` a WP move to `verified` needs
  the WP's newest `wp.status_changed` row in `trace-events.jsonl` (by
  `seq`) to go `-> implemented`, the WP's on-disk status to be
  `implemented` (a lost transition emit otherwise fails open), and, for each
  of `gate: A`, `B` and `C`, the `gate.result` row with the greatest `seq`
  after that row to carry `result: pass`: a later `fail` or `warn` refuses
  even when an older pass exists. Names are exact: `gate-a|b|c` spellings,
  `gate.disabled` rows and the transition's own `gate: verified` row do not
  count. `goalforge-transition.sh` reads the trace strict through
  `goalforge-trace-read` and refuses otherwise (exit 2, stderr `verified
  refused:`). An unreadable trace, or a WP row whose `seq` is not an
  integer, refuses with exit 1 and names the offending line (0-based index
  and content) and the repair: correct or delete that row in
  `<feature-dir>/trace-events.jsonl`, then re-run the transition.
  `--override` skips the check only with `--mode human` (any other mode is
  refused by the human gate, exit 2, before any write) and is recorded as
  `override: true` on the ledger row. Inside the lock the order is respec
  gate, ready-row gate, verified gate; one call gets one refusal. Schema 5
  and unversioned WPs are exempt.
- **Evidence-gated revert exception (`ready→hardened` only).** This one reverse
  edge — re-opening a `ready` WP back to `hardened` to re-develop its goals — is
  NOT a bare FREE-REVERSE move. The edge row stays legal
  (`| ready | hardened | yes | no |`), but the calling stage MUST write the
  transition with `mode: evidence` plus a validated re-harden evidence file
  (`--mode evidence --evidence <path>`; frontmatter `kind`/`locator`/`summary`
  per `references/templates/reharden-evidence.md`,
  `plans/<feature>/<wp>/reharden/<YYYY-MM-DD>-<slug>.md`). A bare-`--reason`
  revert for THIS specific edge is **refused** by the guard: `--reason` alone
  satisfies `reason_required: yes` for every other reverse edge, but the
  `ready→hardened` revert additionally requires the evidence gate. The re-harden
  is PROPOSED with typed evidence attached and recorded via the `reharden.proposed`
  / `reharden.accepted` trace events (see `references/trace-events.md`). The
  reverse `hardened→ready` **re-promotion takes the same three doors as the first
  promotion**: room, the auto-advance predicate and the human. This
  exception adds NO new autonomous edge; goals are revised while the WP sits at
  `hardened`. *(Evidence MANDATORY on `ready→hardened`
  — ledgered decision; ADR: prototype-native-goalforge re-harden edge.)*

For a WP, `abandoned` and `archived` are terminal states reached only by an
explicit out-of-band edit: they are intentionally **not** edge targets here,
so the transition mechanism never moves a WP to/from either, and no goalforge
script writes them either — `goalforge-archive` flips FEATURE overviews only
(`set_field('status','archived')` is invoked on the feature overview and,
under `--supersedes`, the superseded feature's overview; never on a
`wp-*/overview.md`). Both **are** dep-satisfying: `goalforge-frontier.sh` and
`goalforge-validate.sh` treat an `abandoned`/`archived` dep exactly as
`verified` when resolving a sibling's `depends_on`.

## Edges

| from | to | reason_required | human_gated |
|---|---|---|---|
| draft | spec | no | no |
| spec | hardened | no | no |
| spec | ready | no | no |
| spec | executing | no | no |
| spec | implemented | no | no |
| spec | verified | no | no |
| hardened | spec | yes | no |
| hardened | ready | no | yes |
| hardened | executing | no | no |
| hardened | implemented | no | no |
| hardened | verified | no | no |
| ready | spec | yes | no |
| ready | hardened | yes | no |
| ready | executing | no | no |
| ready | implemented | no | no |
| ready | verified | no | no |
| executing | spec | yes | no |
| executing | hardened | yes | no |
| executing | ready | yes | no |
| executing | implemented | no | no |
| executing | verified | no | no |
| implemented | spec | yes | no |
| implemented | hardened | yes | no |
| implemented | ready | yes | no |
| implemented | executing | yes | no |
| implemented | verified | no | no |
| verified | spec | yes | no |
| verified | hardened | yes | no |
| verified | ready | yes | no |
| verified | executing | yes | no |
| verified | implemented | yes | no |

## Reverse-edge note

A reverse (regression) edge is a legitimate operation — e.g. `goalforge-verify`
sending a WP back to `executing`, or a harden re-open `ready→spec`. It is logged
(ledger row with the `--reason`) and never deletes prior evidence: tasks keep
their `verified` status and `commit:` as superseded evidence; the ledger reverse
row is the supersession record.

# Feature status state machine — legal transition edges

Everything below governs FEATURE-level `status:` (a `plans/<feature>/overview.md`
whose frontmatter has `work_packages:`/`feature:` and NO `plan:` key), distinct
from the WP state machine above. `goalforge-transition.sh` selects this table when the
target overview classifies as a feature. Same `|`-delimited machine-parseable
format; a row exists **iff** the feature edge is legal.

## Feature policy (FREE-REVERSE)

Feature states are linearly ordered:

| state | order |
|---|---|
| draft | 0 |
| spec | 1 |
| ready | 2 |
| active | 3 |
| executing | 4 |
| completed | 5 |

- **Forward** edge (`order(to) > order(from)`): legal, `reason_required: no` —
  except out of `draft` and `spec`: for a feature outside the
  `draft -> completed` guard below, the only forward edge out of `draft` is
  `draft -> spec` and the only one out of `spec` is `spec -> ready`. There is
  no `draft -> ready` row and no `draft|spec -> active|executing` or
  `spec -> completed` row, and the one `draft -> completed` row carries a
  three-condition guard, so for a feature outside that three-condition guard, every path from `draft` or `spec` onward passes `spec -> ready`.
- **Reverse** edge (`order(to) < order(from)`): legal, `reason_required: yes` —
  mirrors the WP FREE-REVERSE policy (every later→earlier edge is sanctioned; a
  reverse feature transition needs a `--reason`).
- **Human-gated**: `spec -> ready` is the single spec-approval gate (the
  ratification of a first spec and of a revision alike) and the only feature
  edge that carries `human_gated: yes`. `draft -> spec` is the ungated
  proposal edge. At `schema_version >= 6` `goalforge-transition.sh` enforces
  the gate: `spec -> ready` passes only with `--mode human` (exit 2, stderr
  `human gate refused:` otherwise). A feature has no auto exception, and
  `--override` does not lift the refusal. Schema 5 and unversioned features are
  exempt.
- **Respec edges**: `ready -> spec`, `active -> spec`, `executing -> spec` and
  `completed -> spec` are the reverse rows a spec-invalidating learning takes
  (`--reason "<learning>"`); a feature at `spec` means "a proposal awaits
  ratification". Proposal, ratification marker and apply:
  `references/respec.md`.
- **`completed`** is reached from `executing` or `active` (and, forward-skipping,
  from `ready` or later). One exit is guarded: `draft -> completed` is legal only for a feature with no `spec.md`, exactly one `wp-*/overview.md`, and that sole WP at `status: verified`
  (human ruling H3, "Scoped exit for fast", closed to three conditions by
  OQ8: the fast path is never specced and its one WP cannot reach `verified`
  without clearing harden G1-G4 and verify A/B/C, so this exit bypasses no
  spec-approval gate). `goalforge-transition.sh` checks the three conditions
  on this one edge and names the unmet one in its refusal; no `route:`
  frontmatter is read. `archived` is a terminal state reached ONLY via
  `goalforge-archive` — it is intentionally **not** an edge target here, so the
  transition mechanism never moves a feature to/from `archived`.

## Feature edges

The fifth column `route` is vestigial but kept: every row reads `any`, since
`route:` is retired and no row is scoped by it any more (the `draft -> completed`
guard is the three-condition check above). Every row here still carries five
cells: a row with fewer is an `edge_lookup` error (refused), never read as
`any`. (The WP `## Edges` table above has four columns and reads as `any`.)

| from | to | reason_required | human_gated | route |
|---|---|---|---|---|
| draft | spec | no | no | any |
| draft | completed | no | no | any |
| spec | draft | yes | no | any |
| spec | ready | no | yes | any |
| ready | draft | yes | no | any |
| ready | spec | yes | no | any |
| ready | active | no | no | any |
| ready | executing | no | no | any |
| ready | completed | no | no | any |
| active | draft | yes | no | any |
| active | spec | yes | no | any |
| active | ready | yes | no | any |
| active | executing | no | no | any |
| active | completed | no | no | any |
| executing | draft | yes | no | any |
| executing | spec | yes | no | any |
| executing | ready | yes | no | any |
| executing | active | yes | no | any |
| executing | completed | no | no | any |
| completed | draft | yes | no | any |
| completed | spec | yes | no | any |
| completed | ready | yes | no | any |
| completed | active | yes | no | any |
| completed | executing | yes | no | any |

## Feature reverse-edge note

A reverse feature edge (e.g. re-opening a `completed` feature back to `executing`
for a follow-up WP) is legitimate: logged as a ledger row with its `--reason`,
never deleting prior WP evidence. `archived` remains out of scope — use
`goalforge-archive` for the terminal move.
