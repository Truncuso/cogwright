# Respec edge — spec-altitude loop-back

A learning that falsifies a requirement in an approved `spec.md` returns to
spec altitude through one declared edge. The stage only PROPOSES the revision;
a human ratifies it on `spec -> ready`, which is the feature's single
spec-approval gate for a first spec and a revision alike. It is the
spec-altitude twin of `redecompose/` (the WP-altitude loop-back): the same
pure-diff-then-route shape and the same supersede-in-place ledger.

## Respec edges

A feature past spec approval enters a respec through one of the existing
reverse rows of the `## Feature edges` table (`references/state-machine.md`),
each `reason_required: yes`:

- `ready -> spec`
- `active -> spec`
- `executing -> spec`
- `completed -> spec`

Take it with `goalforge-transition.sh <feature> spec --reason "<learning>"`.
A feature at `spec` means "a proposal awaits ratification"; the chain driver
routes it back into `goalforge-spec`. The only way on is `spec -> ready`.

## Proposal

The stage writes one proposal dir and never touches `spec.md`:

```
<feature>/respec/<YYYY-MM-DD>-<slug>/
  proposed-spec.md   a complete candidate spec.md
  diff.json          goalforge-respec-diff.sh spec.md proposed-spec.md
```

That is `respec/<YYYY-MM-DD>-<slug>/proposed-spec.md` under the feature dir.
Each goal facet the revision changes gets a row in the proposal's own
`## Goal Changelog` (the writer creates the H2 when absent), written by the one changelog
writer:

```bash
bash scripts/goalforge-goal-changelog.sh append <proposal>/proposed-spec.md <facet> "<old>" "<new>" --reason "<learning>"
```

When the revision changes or drops a behaviour, read `${CLAUDE_PLUGIN_ROOT}/references/test-design.md`
sections 4 and 6 before you write the proposal. List the tests that name the behaviour, because a
stale test often still passes. Write the record of each removal into `proposed-spec.md`: the
ratification is then the human's approval of it.

For a first spec there is no approved content to protect: `spec.md` itself is
the proposal, written at `draft -> spec`, and no `respec/` dir exists.

## Diff buckets

`scripts/goalforge-respec-diff.sh <approved> <proposed>` is pure (no status
write, no file write) and emits one JSON object:

```json
{"unchanged":[id], "changed":[id], "dropped":[id], "added":[id],
 "ambiguous":[{"dropped":id, "added":id}], "goal_facets_changed":[facet]}
```

- The key is the `C<n>` id of each `### C<n>` subsection under
  `## Interface Contract`. Two bodies are equal iff their sha256 after the
  `goalforge-feature-hash.sh` slice normalization (trailing-whitespace-stripped,
  LF-normalized) is equal.
- `unchanged` — kept key, equal body. `changed` — kept key, any normalized-body
  difference. The script never judges whether new wording keeps the meaning;
  the human judges that at ratification.
- `dropped` / `added` — key only in the approved / only in the proposed spec.
- `ambiguous` — a dropped key and an added key with equal bodies (a renumber).
  Never auto-resolved; the human decides rename versus replace.
- `goal_facets_changed` — each frontmatter `goal.<facet>` that differs.

## Ratification marker

`RATIFIED` in the proposal dir, exactly one line:

```
ratified_by: human date=<YYYY-MM-DD> sha256=<sha256 of proposed-spec.md> diff_sha256=<sha256 of diff.json> base_sha256=<sha256 of spec.md as ratified> reply=<verbatim reply>
```

The stage writes it only inside the Step 3 `yes` branch of an attended run.
Under `SDD_AUTONOMY=unattended` the stage writes the proposal and parks; it
never writes `RATIFIED`. `date=` equals the proposal dir's `<YYYY-MM-DD>`.

## Order

1. `RATIFIED` (the human's `yes`).
2. `bash scripts/goalforge-respec-apply.sh <feature> <proposal>`.
3. `goalforge-transition.sh <feature> ready --from spec --mode human --reason "<ratification>"`.

## Apply

`goalforge-respec-apply.sh` is the only writer of a revised `spec.md`. It
refuses (exit 1, no write) when `RATIFIED` is absent or malformed (any of
`date=`, `sha256=`, `diff_sha256=`, `base_sha256=` missing), when `sha256=` or
`diff_sha256=` does not match the current bytes, when `spec.md` is neither the
applied state (`sha256=`) nor the ratified base (`base_sha256=`), or, from the
base, when a changed goal facet has no added `## Goal Changelog` row.

It takes `flock` on the feature's transition lock file (the same lock
`goalforge-transition.sh` holds while it writes a status) before it reads
the `spec.md` state and holds it through its last write, so two applies on
one base cannot both apply, no status write lands between the check and the
writes, and no supersede write reverts a concurrent status write. A
read-only pre-pass over every WP computes every remaining refusal before the
first write:

- **Unparseable slice.** `contract_slice` is read as a YAML flow list
  (`[C2, C3]`) or a block list (`contract_slice:` then `- C<n>` lines at any
  indent), items optionally quoted, a trailing ` # comment` stripped. A value
  that does not parse fully into `C<n>` ids refuses the apply, naming the WP
  (fail-closed: an unread slice never silently skips a WP).
- **In flight** (human ruling H2, "Refuse apply"). A WP at `hardened`,
  `executing` or `implemented` whose `contract_slice` names a `changed`,
  `dropped` or `ambiguous[].dropped` key refuses the apply, naming the WP.
  The renumber rule: an `ambiguous` pair's dropped id counts as affected for
  this refusal only; supersede and reharden still leave `ambiguous` keys
  untouched. The walk-back target depends on the status: a `hardened` WP
  walks back to `spec` (`goalforge-transition.sh <wp> spec --reason
  "<respec>"`), where harden redevelops it against the new spec.md; an
  `executing` or `implemented` WP walks back to `ready`
  (`goalforge-transition.sh <wp> ready --reason "<respec>"`). The human then
  reruns the apply, whose reharden step writes each `ready` WP's durable
  evidence file. A status line with a trailing ` # comment` is read without
  it, so `status: executing # note` still refuses.

Then, each step skip-if-present so a partial apply resumes:

1. **Supersede, never delete.** Each `verified` WP whose `contract_slice`
   names a `changed` or `dropped` key gains `superseded_by:` and a dated
   `## Supersession` note. It keeps `status: verified` and every prior file
   (`redecompose/SKILL.md`, dropped-verified). Never archived, never removed.
   On a later revision `superseded_by:` is rewritten to name the latest
   proposal, and the one `## Supersession` section keeps one note per
   proposal (a note already present for this proposal is skipped).
2. **Reharden evidence.** Each such `ready` WP gains
   `<wp>/reharden/<YYYY-MM-DD>-respec-<proposal-dir>.md` (one file per
   proposal) with
   `kind: execution-learning`, `locator:` the proposal's `diff.json`, and
   `since_ready_ts:` the WP's last `-> ready` ledger ts read under the lock
   (`none` when it has no such row). The
   revert itself (`ready -> hardened --mode evidence`) runs at the next harden
   entry; the way back to `ready` is the gate of §Re-entry.
3. **Copy** `proposed-spec.md` over `spec.md` byte for byte.

Every date the apply writes is `RATIFIED` `date=`, never the wall clock, so a
rerun on a later day finds its own effects. `ambiguous` keys are reported,
never acted on. A rerun on the applied state is an exit-0 no-op: the spec
copy is the last step, so `applied` means the WP steps already ran, and they
are skipped entirely (a WP whose status moved since is not touched). The apply
makes no status write and no transition, and prints a JSON report naming the
superseded and reharden WPs.

The report key `checks_to_revisit` holds one object per superseded or reharden
WP: `{"wp": "<slug>", "command": "<goal.verification.command>", "oracles": ["<text>"]}`.
Before you decide for each which tests to keep, change or retire, read
`${CLAUDE_PLUGIN_ROOT}/references/test-design.md` sections 4 and 6. A WP
without a readable goal is listed with an empty command and no oracles. On a
rerun of the applied state the list is empty.

**Reharden gate (`goalforge-transition.sh`).** A transition, not an apply,
check. Inside its flock section, transition.sh re-reads the WP's status and
applies the rule of the WP's `schema_version`. At `schema_version >= 6` it
refuses to move the WP to `executing`, `implemented` or `verified` from any
FROM unless a `-> ready` ledger row with `from: hardened` and a ts strictly
greater than the maximum `since_ready_ts:` over every `reharden/*-respec-*`
file exists, so the `spec -> ready` and `hardened -> spec` shortcuts do not
clear it. Below 6 (schema 5 or unversioned) it refuses only to move a `ready`
WP forward, and any `-> ready` row with a ts strictly greater than that
maximum satisfies it. Any file
without that value refuses (fail-closed), and the refusal branches on the WP's
ledger: when it holds no `-> ready` row, it says to record
`since_ready_ts: none` in that file (no re-harden instruction); otherwise it
names the ts of the WP's latest `-> ready` row as the value to record. The
maximum is taken over every file's recorded value, not the first file by name
order (a `none` value ranks below any ts). The ordering uses
recorded values only, never file mtime or name, so a checkout or copy does
not re-block a re-approved WP. The stale refusal names the newest file and
the next step, `harden re-entry (references/respec.md §Re-entry), then
hardened -> ready`; §Re-entry below is the procedure. No new edge, no new
trace event.

## Re-entry

Harden owns the re-entry of a WP whose newest `reharden/*-respec-*` file is
not yet answered by a later `hardened -> ready` row. It admits the WP in two
states:

- At `ready`. Harden first reverts it with the evidence file the apply
  wrote:
  `goalforge-transition.sh <wp-dir> hardened --mode evidence --evidence <respec file> --reason "<text>"`.
  `ready -> hardened` is a reason-required reverse edge, and the evidence
  file has the shape of `references/templates/reharden-evidence.md`.
- At `hardened`, after that revert.

On re-entry the gates run as follows:

- G1 is skipped on re-entry: it is not re-run, because `goalforge-frontier.sh` lists only `status: spec` WPs as hardenable, and the WP's dependencies were satisfied at its first harden.
- G2 re-runs.
- G3 runs under the same `goalforge-g3-needed.sh` rule as the first harden: exit 0 reviews, exit 1 skips, exit 2 is never a skip. Before a round, see "The round cap on re-entry" below.
- G4 skips its `-> hardened` write, because the WP is already `hardened`, and records the narrow hash. G4 still emits its `gate.result` row with gate `G4` and result `pass` to `trace-events.jsonl`.
- Prior `harden.round` rows still count toward the stop rule: `goalforge-harden-stop.sh` counts every round of the WP since its last `--reset`.

The WP then takes the `hardened -> ready` gate through the same three doors as the first harden, in this order: `--mode room`, `--mode auto`, `--mode human` (conditions: `harden/SKILL.md`).
Every door writes the `from: hardened` ready row that clears the reharden gate.

### The round cap on re-entry

When G3 is due, ask `goalforge-harden-stop.sh <wp-dir> --check` before the plain call. It writes nothing.

- **Exit 0:** run the round as `harden/SKILL.md` G3 says.
- **Exit 2:** repair the cause once and rerun, then stop (come-back: `stuck`).
- **Exit 3:** find the reason. The output names `round-cap` or `token-ceiling`. `already parked` names no reason: read `reason` in the WP's last `harden.parked` row in `trace-events.jsonl`.
  - **`round-cap`, and the change is ruling-only:** do not run G3. Make no plain call, so that no `harden.parked` row is written, and do not use `--reset`. Record the skip as shown below and go on to G4. Verify gates B and C check the change on the build.
  - **`token-ceiling`:** make the plain call and stop, also for a ruling-only change (come-back: `boundary`).
  - **Every other case:** make the plain call and stop (come-back: `stuck`).

`--reset` is only for a human who asks for another review round.

**The baseline** is the version that the human last approved: the first commit that holds the WP's last `hardened -> ready` ledger row with mode `human`. That row must be later than the WP's last `harden.round` row. Compare the two `ts` values. Commit an approval before any other edit of the WP; otherwise the baseline already holds that edit and the diff does not show it. `<ledger>` is the file name of the transition ledger (`references/schema.md` § Transition ledger).

```bash
row="$(jq -Rr 'select(fromjson? | .wp == "<wp-id>" and .from == "hardened" and .to == "ready" and .mode == "human")' "<PLANS_ROOT>/<feature>/<ledger>" | tail -n 1)"
baseline="$(git -C "<PLANS_ROOT>" log --reverse --format=%H -S "$row" -- "<feature>/<ledger>" | head -n 1)"
if [ -z "$baseline" ]; then
  echo "no baseline: the change is not ruling-only" >&2
else
  git -C "<PLANS_ROOT>" show "$baseline:./<feature>/<wp-id>/overview.md" | grep '^status:' | head -n 1   # must be ready or executing
  git -C "<PLANS_ROOT>" diff "$baseline" -- "<feature>/<wp-id>/overview.md"
fi
```

**The change is ruling-only** when every change in that diff to the `goal` block, `owned_files`, `depends_on`, `contract_slice`, `severity`, `register` or `task_type` carries out a ruling that is recorded with `answered_by: human` and a quoted reply. Changes to status, dates, the goal hash, ticks, the checklist, notes and the changelog do not count.
It is not ruling-only when one of these holds:

- `row` or `baseline` is empty, or the row is not later than the last round.
- `overview.md` in the baseline commit is not at status `ready` or `executing`: the approval was committed together with a later edit.
- The diff has no counted change.
- One counted change has no such ruling.

Record the skip with both commands. The decision names the ruling and the baseline commit:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-decision.sh" record --feature-dir <PLANS_ROOT>/<feature> --wp <wp-id> --kind choice \
  --what "G3 skipped at the round cap: the change is ruling-only" --why "<ruling and quoted reply>; baseline <commit>" --reversible yes
"${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-trace-emit" --feature-dir <PLANS_ROOT>/<feature> \
  --event '{"type":"gate.result","wp":"<wp-id>","gate":"G3","result":"pass","reason":"skipped: round cap, ruling-only change"}'
```

### Resume without the gates

A hardened WP resumes harden at the hardened -> ready gate without re-running G1-G4 when its latest `-> hardened` ledger row has `from: spec`, or when trace-events.jsonl holds a `gate.result` row for the WP with gate `G4` and result `pass` whose ts is later than that ledger row's ts.
A tie or a missing trace row fails closed and the gates re-run.
A hardened WP with any other latest `-> hardened` FROM is a re-entry whether or not a respec file exists, unless that G4 row exists.

A WP at `executing`, `implemented` or `verified` first walks back with `goalforge-transition.sh <wp-dir> ready --reason "<text>"` (or `hardened --reason`) before re-entry.

## Ledger

No new row type. Status rows stay in the transition ledger (schema.md § Transition ledger) (single writer
`goalforge-transition.sh`); goal rows come from `goalforge-goal-changelog.sh`;
the supersede marker is the `superseded_by:` + `## Supersession` shape of
`redecompose/`. The proposal dir (proposed-spec, diff, RATIFIED) is retained
after the apply as the record of what was ratified.

## Enforcement limit

The marker records, not proves, a human reply. `goalforge-transition.sh`
enforces `--mode human` on the `human_gated: yes` feature edge `spec -> ready`
at `schema_version >= 6` (`state-machine.md`, Feature policy), but
`--mode human` is self-asserted: neither it, the marker nor the sha256
bindings, which tie a ratification to the exact proposal, diff and base
bytes, prove who wrote the line.
