# Come-backs: the seven reasons to return to the human

Between two human approvals an agent works alone. It returns to the human for
exactly the seven come-backs below. Everything else it decides, records and
continues. Being unsure is not on the list.

This file is the one place for the meaning of the ids, the mapping of every stop
in the chain, and the counters behind `stuck`. How attended and unattended runs
differ: `references/autonomy-policy.md`.

## The seven

| id | Return when |
|---|---|
| `boundary` | the next step is irreversible, publishes something (push, pull request, release), sends repository context out of the session without a standing approval, or spends more than the approved budget |
| `goal-change` | the goal, its verification or the WP contract (`owned_files`, premises) must change, or the goal and the tests contradict each other |
| `stuck` | the work failed again after a rethink, or a blocker stands after one repair |
| `done` | the work is finished and a human must see or judge the evidence |
| `hard-to-reverse` | a design choice has two or more options and undoing the choice later is expensive |
| `taste` | the answer is what the human likes; no evidence can settle it |
| `new-dependency` | a new library, service or external tool would stay in the project; throwaway helpers are free |

When two ids fit, `boundary` wins, then the more specific one:
`new-dependency` before `hard-to-reverse`, `taste` before `hard-to-reverse`,
`goal-change` before `stuck`.

The machine source of the ids is the `kind` enum of `come_back.raised` in
`references/trace-events.md`. The table above must list the same ids; there is no
eighth. They are the only legal values for that field and for the reason of a park.
A `human_required` starts with one of them, in the form `<come-back id>: <reason>`.
Any set value of it holds `hardened -> ready` under room and auto, also one without
an id (`references/state-machine.md` §Policy).

### The one standing approval: the second opinion of verify gate C

This call sends repository context to another provider. The `second_opinion` row in
`references/dispatch.yaml` is the human's standing approval for it, so that a routine
call does not interrupt the human each time.

- An attended run makes a triggered call without asking. It is not a `boundary` stop.
  The trigger is in `verify/SKILL.md`, gate C.
- The approval holds only where the rules of the repository and of the user allow the
  provider that the row names. The row ships with this package, so it cannot know the
  rules of the repository it runs in. Where they do not allow it, make no call, record
  the skip with reason `egress-withheld` and continue.
- `egress: none` in the feature's `spec.md` frontmatter withdraws it for that feature; in
  the `second_opinion` row itself, for every feature. `goalforge-second-opinion.sh` reads
  both and records the skip.
- An unattended run never makes the call, because nobody is there to stop a transfer
  that should not happen. It records the skip and continues; it does not come back.
  With `SDD_AUTONOMY=unattended` the script itself refuses the call.
- The approval covers no other transfer.

## At any point of doubt

1. Look the situation up in the stop mapping below and do what its row says.
2. No row fits: test it against the seven. One fits: come back with that id.
3. None fits: decide, record the decision, continue. Use kind `choice` when you
   picked between options and `assumption` when you filled a gap in the spec or
   the question:

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-decision.sh" record --feature-dir <PLANS_ROOT>/<feature> \
     --wp <wp-id> --kind choice|assumption|approach-switch|scope --what "<text>" --why "<text>" --reversible yes|no
   ```

The human reads every recorded decision in the done report, so an unrecorded one
is hidden from them.

## Stop mapping

Every stop in the chain has one row. "Not a come-back" means the agent does not
return to the human with an id; the row says what happens instead.

| Stop | Where | Becomes |
|---|---|---|
| repeated failed attempts at building the WP | execute | `stuck`, when `goalforge-stuck.sh` exits 3 |
| the same gate fails twice | verify | `stuck`, when `goalforge-stuck.sh` exits 3 |
| harden round cap (2 rounds) | harden | `stuck`; a re-entry whose only change is a human ruling goes on without a third round, see `references/respec.md` §Re-entry |
| `SDD_WP_TOKEN_CEILING` reached | execute, verify | `boundary` (spend) |
| `SDD_HARDEN_TOKEN_CEILING` reached | harden | `boundary` (spend) |
| dependency deadlock: an unmet `depends_on` that no runnable WP can meet | run | `stuck`; the report names the blocking dependency and the options |
| fail-closed judge with an empty or unknown `block_on` | verify | `goal-change`; the verification itself is broken |
| blocking verdict of an adjudicator on a question that evidence can settle | all stages | not a come-back: a finding to fix; the same verdict again -> `stuck` |
| goal gate with `strategy: human` | execute | `done`; the human checks the evidence |
| architectural bet: two or more hard-to-reverse options | all stages | `hard-to-reverse` |
| irreversible operation, or egress that carries repository context | all stages | `boundary`; the second opinion of verify gate C has a standing approval, see above |
| spec ratification (`spec -> ready`) | spec | not a come-back: the approval of the alignment session |
| `hardened -> ready` that room does not cover | harden, run | not a come-back: the per-WP approval |
| premise-blocked return, or a needed file outside `owned_files` | execute, verify | `goal-change`; the WP contract must change |
| question whose answer changes the goal or its verification | harden | `goal-change` |
| route verdict grows from `fast` to `standard` | harden | `goal-change` |
| open question about a preference | all stages | `taste` |
| vague question that fits none of the seven | all stages | not a come-back: decide and record kind `assumption` |
| goal judge and second opinion disagree | verify | `done`; the human judges both verdicts, and that verdict is the gate C result |
| gate disabled after two failures (`gate.disabled`) | verify | `stuck` |
| gate B with a CRITICAL or HIGH finding, or any gate C fail | verify | not a come-back: back to `executing` for one fix round; the same gate failing again -> `stuck` |
| last-WP integration review finds a blocker | verify | not a come-back: a finding to fix, the feature stays `active`; a blocker in the repeated review -> `stuck` |
| last-WP integration review in an unattended run | verify | not a come-back: it runs; `done` follows once it is clean |
| `human_required` set, or production with severity HIGH, at execute entry | execute | not a come-back: settled at `hardened -> ready`; no second gate |
| on-disk status matches no step | run | `stuck`, once one repair attempt has failed |
| missing required tool (harness check) | execute | `stuck` |
| `EscalationRequired` after the one-tier hop, or with the provider list exhausted | execute | `stuck` |
| script error (exit 2) that one repair does not clear | all stages | `stuck` |
| upgrade that changes a lockfile | all stages | `new-dependency` |

## Who counts what

| Counter | Counts | Says stop with |
|---|---|---|
| `goalforge-stuck.sh <wp>` | failed attempts in execute and failed gates in verify, per WP, across commits and sessions | exit 3 |
| `goalforge-gate-budget.sh` | fails of one gate in this session since the last commit, over all WPs of the feature | exit 4 |
| `goalforge-harden-stop.sh` | review rounds of one WP in harden | exit 3 |
| the stage itself | the "one repair", "one hop" and "again" cases of the mapping | your own second failure |

`goalforge-stuck.sh` reads the WP's trace rows after one start: the last
`hardened -> ready` or `spec -> ready` move, or the newest answer to a `stuck`
come-back, whichever is later. A walk-back to `ready` is no start. The answer row starts
the count and is not itself an approach switch. The script cannot tell which stage raised
a `stuck`, so it reads the first `approach-switch` row after an unanswered one as the answer:
record the human's answer before you record a switch of your own.

- **Execute** is stuck when a finished attempt fails after an approach switch, or
  when three finished attempts fail without a recorded switch. A passing gate A
  clears the count.
- **Verify** is stuck when the same gate (A, B or C) has failed twice. Neither a
  pass nor a switch clears that count.

Run it after every failed attempt and every failed gate and follow its exit code;
do not count yourself. Exit 0: continue. Exit 3: come back with `stuck`. Exit 2:
script error, or no gate row under this `<wp-id>`, which is the WP directory name;
repair the cause once and rerun. On exit 3 it has written the report
`<wp>/realign-<date>.md`, emitted the `come_back.raised` row and printed the path.

## How to come back

1. **Report.** Write down what happened, the evidence, the options and the one
   answer you need. `stuck` from `goalforge-stuck.sh`: its report exists, add what
   you learned. `done` for a feature: `goalforge-done-report.sh <feature>` writes
   `<feature>/done-report.md`. Every other case: a section in `<wp>/findings.md`,
   or in `<feature>/findings.md` when no single WP is concerned.
2. **Emit** one row, attended or not. Skip this when `goalforge-stuck.sh` exited 3,
   because it has emitted the row. Skip it too when the same come-back is already
   raised and unanswered.

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-trace-emit" --feature-dir <PLANS_ROOT>/<feature> \
     --event '{"type":"come_back.raised","wp":"<wp-id>","kind":"<id>","summary":"<one line>","report_ref":"<feature>/<wp-id>/findings.md"}'
   ```

   `wp` is `null` (no quotes) for a feature-level come-back. `report_ref` is
   relative to the plans root.
3. **Leave `status:` as it is.** A come-back never advances a status.
4. **Ask or park.** Unattended: follow the park protocol in
   `references/autonomy-policy.md`. Attended: render the stage report and wait for the
   answer.

   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/goalforge-stage-report.sh" <stage> <wp-id> --json <report.json> --feature-dir <PLANS_ROOT>/<feature>
   ```

   `<report.json>`:

   ```json
   {"changed": [],
    "issues": [{"text": "<what happened>", "ref": "<feature>/<wp-id>/findings.md#<heading>", "owner": "human"}],
    "next_gate": {"ask": "<the one answer you need>", "ref": "<feature>/<wp-id>/findings.md#<heading>"}}
   ```

   - `ref` points into the report of step 1 as `<path>:<line>` or `<path>#<heading>`;
     a bare file is refused.
   - `<stage>` is `capture`, `spec`, `harden`, `execute` or `verify`. A come-back that
     `goalforge-run` raises uses the stage it was in or was about to enter.
   - For a feature-level come-back, `<wp-id>` is the feature name.
5. **Take the answer.** After a `stuck`, first record the human's answer with
   `goalforge-decision.sh` and quote the reply in `--why`. Only a human's answer may be
   recorded this way.

   - **The answer is `stop`:** use kind `scope`. The `stuck` stays open and no attempt
     runs on the WP. Only a later answer of the human closes a `stuck` that was
     answered with `stop`. Only the human may give the WP up for good (`abandoned`).
   - **Any other answer:** use kind `approach-switch`. That row closes the `stuck` and
     starts a new count.
   - **A `stuck` of the feature (`wp` is `null`), answered with `stop`:** the run ends
     for the feature. The integration review does not start again before another answer
     of the human. Record every answer to it without `--wp`. Such a `stuck` is open while
     the newest `come_back.raised` row with kind `stuck` and `wp` `null` has no later
     `approach-switch` row with `wp` `null`.

   `goalforge-stuck.sh --open <wp-dir>` says whether a `stuck` is open: exit 0 no,
   exit 3 yes (it prints the path of the report), exit 2 error. A WP with an open
   `stuck` is not runnable: run skips it, and execute and verify do not start on it.

   While a `stuck` is open, `goalforge-transition.sh` refuses the move from `hardened`
   or `spec` to `ready` with `--mode room` and with `--mode auto`. It takes the move with
   `--mode human`, because that is the human's answer, and the move closes the `stuck`.

   A changed goal, verification or `owned_files` goes through harden again before the
   build continues (`references/respec.md` §Re-entry).

## Finding register

Fix rounds work from one table per WP in `<wp>/findings.md`:

| n | severity | confidence | where | finding | route | status | resolved_by |
|---|---|---|---|---|---|---|---|
| 1 | HIGH | high | `src/a.py:12` | one sentence | fix | open | |

- `confidence` is high, medium or low. Check a low-confidence finding against the
  code before you give it a route.
- `route` is `fix` or one of the seven ids.
- A finding closes when `resolved_by` quotes the line that resolves it. A finding
  closed with a quoted line needs no further review round.
