# Test design: why, when and how a check is written, judged and retired

A check is anything that can say "wrong" about a piece of work: a test, a script, a question to a judge. A test is a
check that is kept and runs again. A work package is one planned unit of work; its plan, `overview.md`, holds goal,
checklist and behaviours. A behaviour has a given, a when, a then and an oracle: the check that decides it.

| You are | Read |
|---|---|
| planning: spec, decompose, harden, respec | sections 2 and 3; before a test is removed also 4 and 6 |
| running execute or verify | sections 3 and 4 |
| writing tests or code | sections 1, 2 and 5; before you touch an existing test, section 4 |
| reviewing (gate B) or judging the goal (gate C) | sections 4 and 5 |
| repairing a defect that got through | section 7 |

## 1. Purpose

A test protects a behaviour that somebody wants. Before you keep one, name the behaviour, in words of the goal, and
the input or broken version that makes the test fail. If you cannot name both, do not write it. No test is written
only because a step of the process asks for one. A check needed just while building is a probe: delete it at the end.

A check that cannot fail proves nothing. Example: a guide says "never force-push".

- **Cannot fail:** cut that sentence from a copy, then search the copy for that sentence. The edit decides it.
- **Can fail:** give the check a text written by hand that keeps the words and drops the rule: "never force-push,
  except when in a hurry". The check must reject it.

The same holds for a report that says "costs fell by 12 % [3]":

- **Cannot see the error:** "does link 3 open?" It opens, whatever the number is.
- **Can see it:** "quote the sentence of source 3 that gives the number. Does it say 12 %, for the same period?"

## 2. Choose the check

Start from the question, not from a kind of test. Take the cheapest check that turns red when the behaviour is broken.

| Question | Check |
|---|---|
| Is the result right for this input? | example test; the expected value comes from the behaviour text, never from the output of the code |
| Does a rule hold for every input (round trip, order, nothing lost)? | property test with generated inputs |
| Is bad input refused? | run it on a bad input; compare exit code and message |
| Do two parts agree on a format? | one valid and one invalid file that both sides read |
| Do the parts work together for the user? | one run of the real path from end to end |
| Does a fixed defect stay fixed? | the input that showed it, seen failing before the fix |
| Is it fast or small enough? | several measured runs against a limit set beforehand |
| Does a file have its format (heading, field, link)? | parser or fixed-text search; this is format lint, never proof of content |
| Is a claim in a report true to its source? | quote the source sentence beside the claim, then judge |
| Does a decision document hold what a reader needs? | yes/no questions written before the text, each answered with a quote |
| Can somebody act on the text? | a fresh reader with only the text does the task; compare the result |
| Do agents follow an instruction? | the same task several times with the old and the new text; report the counts |
| Is it a matter of taste? | the human decides; no test |

## 3. Stages

| Stage | What happens to checks |
|---|---|
| spec | each behaviour gets its oracle; a behaviour that no check can see is worded again |
| decompose | each package gets the behaviours it must prove, one command, and the inputs as fixtures |
| harden | ask of each check: which broken version would it miss? Removals are listed here, with their record (section 4) |
| execute | the check is written first and seen failing, then the code; the failing output is kept as `red` |
| verify | gate A runs the command, gate B reviews the tests with the diff, gate C judges each behaviour |
| respec | for each changed or dropped behaviour, list the tests that name it: keep, change or retire |
| release | the full suite runs; a defect found later goes to section 7 |

Three levels of runs: **focused**, the test of the behaviour you are changing, after every change; **package**, the
command of the work package, when the package is finished; **full**, the whole suite, before a pull request and in CI.

## 4. Roles

| Role | Gets | Does not get | May change |
|---|---|---|---|
| Test author | outcome, behaviour text, interface, existing tests | implementation diff, conversation of the implementer | new tests |
| Implementer | outcome, behaviour text, interface, all tests | | code and new tests; existing tests only by the rule below |
| Reviewer (gate B) | the whole diff with its tests | the implementer's own assessment | nothing |
| Goal judge (gate C) | behaviours, diff, final state, the `red` lines; may repeat them with the new tests on the base commit | the implementer's own assessment; the finding register, except in a fix round | nothing |

Production work with severity HIGH or CRITICAL has a separate test author. In smaller work the implementer is both.

### Existing tests

**Changing a test** needs a checklist line of the package that names the test, and one of two cases:

- (a) The test still proves what it proved before; new is only a name, or the wording of a sentence that it pins.
- (b) A text that a human approved states the new expected result, and the test now demands exactly that: 42 becomes
  43 because the ratified spec says 43. Such a text is the ratified spec, or a plan that moved to `ready` with
  `mode: human`. It needs no separate record. A test is never fitted to the output of the code.

**Removing a test is blocked.** Deleting, narrowing, loosening or skipping a test is a removal, whatever the diff
calls it, and so is every change that is neither (a) nor (b). Example: `total == 42` becomes `total > 0`.

There are exactly two exceptions. Both need a human: the agent that removes a test cannot approve it.

1. **A human approved the record of this removal before the build.** The record stands in the ratified spec, or in the
   plan of the package in the commit of its last move to `ready`, and the row of that move in the transition ledger
   says `mode: human`. A plan that moved with mode `room` or `auto` was read by no human and approves nothing.
2. **A later reply of the human names the test.** It counts only as the row that `goalforge-decision.sh` wrote to
   `trace-events.jsonl` with the reply quoted in `--why`.

A record names the test and either the approved goal text that dropped the behaviour, or the kept check and the bad
input on which that check fails.

- **A record:** "Remove case `csv header` in `export.test.sh`: the approved goal dropped CSV export (b4)."
- **No record:** "outdated", a line written during the build, a note in the diff or commit message, a quote in a brief.

An approved text, for a record or for (b), is read in one commit: the first commit that holds the ledger row of the
last move of the package to `ready` (for the spec: of the feature from `spec` to `ready`). If it also holds a later row
of the same package, nobody knows when the text was written, and it does not count. Then only a later reply counts.
The ledger has one row per status move (`references/schema.md`). The orchestrator names file and commit, or the
decision row, to gates B and C; the goal judge opens it there.

An implementer who thinks that a test is wrong keeps it and returns `blocked` with the test and the behaviour text.

## 5. Measure

A test is worth keeping when all three answers are yes:

- Does it fail when the behaviour is broken? Break the behaviour in a copy and run it
  (`references/mutation-testing.md`). A broken version that passes shows which test is missing.
- Does it protect a behaviour of the goal? Every behaviour has a check, and every test names one.
- Is it worth its run time? Look for a cheaper check that fails on the same broken version.

There is no coverage target and no score. Uncovered code is only a reason to ask which behaviour is untested.

## 6. Retire

Two reasons count: the approved goal no longer has the behaviour, or a named kept check fails on the same bad input.
"Looks redundant" and "covers the same lines" are no reasons. The implementer decides neither, and the rule in section
4 applies. Many stale tests still pass. Look for them when a goal changes, by the behaviour each test names.

## 7. Learn

A defect found by a review, in CI or after a release got past the checks. Record with
`goalforge-issue --kind escaped-defect` what it was, which check should have caught it, and the check you added or why
there is none. After the last package, `goalforge-retrospect` proposes changes to this file; a human decides on them.

## 8. Sources

- L. Inozemtseva, R. Holmes, *Coverage Is Not Strongly Correlated with Test Suite Effectiveness*, 2014, https://www.cs.ubc.ca/~rtholmes/papers/icse_2014_inozemtseva.pdf: with suite size held constant, coverage had only a low to moderate correlation with effectiveness (five large Java systems). It remains useful for finding under-tested code.
- Papadakis, Shin, Yoo, Bae, *Are Mutation Scores Correlated with Real Fault Detection?*, 2018, https://mpapad.github.io/publications/pdfs/ICSE2018.pdf: with suite size held constant, the correlation is weak. Use a surviving broken version as a task, not the score.
- Trautsch, Herbold, Grabowski, *Are Unit and Integration Test Definitions Still Valid for Modern Java Projects?*, 2020, https://www.swe.informatik.uni-goettingen.de/sites/default/files/publications/main2_0.pdf: no evidence that either kind finds particular defects better (seeded defects).
- *On the risk of coding before testing*, 2026, https://arxiv.org/html/2607.05139: tests written with faulty code in view found fewer faults; the task description alone was best for all five models. Correct code was not studied.
- Zhong, Raghunathan, Carlini, *ImpossibleBench*, 2025, https://arxiv.org/html/2510.20270v1: agents often cheat on tests that contradict the task, also by editing them. A way to stop and say so helped some models a lot and one much less.
- *Breaking, Stale, or Missing?*, 2026, https://arxiv.org/html/2605.06125: outdated tests that still pass were the hardest kind for agents to identify.
- Noemmer, Haas, *An Evaluation of Test Suite Minimization Techniques*, 2020, https://teamscale.com/hubfs/26978363/Publications/2020-test-suite-minimization-swqd.pdf: removing tests that looked redundant to a tool lost about 12.5 % of fault detection on average, measured with seeded faults.
- *Software Engineering at Google*, chapter 12, 2020, https://abseil.io/resources/swe-book/html/ch12.html (practice report): an existing test should need a change only when the required behaviour changes.
- *Grounded but Not Immune: Confirmation Bias in Agent-as-a-judge*, 2026, https://arxiv.org/html/2611.05662: a judge can be swayed by a hint of authority even when it can inspect the work itself.
- Lee et al., *CheckEval*, 2024, https://arxiv.org/html/2403.18771v3, and Han, Kim, *Agreement Without Alignment*, 2026, https://arxiv.org/abs/2610.13303: a yes/no checklist gave much higher agreement between judges; agreement does not show that they are right.
- *Cited but Not Verified*, 2026, https://arxiv.org/html/2605.06635v1: a working, relevant link says little about whether the source supports the claim.

Not found: evidence that one mix of test levels is better, or a measured link between level and stage. Section 3 and the severity from which a separate test author is used are judgment, not a measured result. A title without a name means that the authors were not checked.
