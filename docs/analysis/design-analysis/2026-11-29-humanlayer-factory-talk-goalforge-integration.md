---
title: HumanLayer "12 Rules" talk x goalforge — integration analysis
type: analysis
date: 2026-11-29
status: draft
scope: cogwright (goalforge) — practices, tooling, visual alignment, install and sharing
supersedes: none
---

# HumanLayer "12 Rules" talk x goalforge — integration memo

Date: 2026-11-29. Question: what from the talk and its named tooling should goalforge adopt, through which clean path (tickets, maps, ideas), which tools help, and what a clean install for other people needs. The dispositions below were proposals from an agent analysis session on 2026-11-29; the maintainer ruled on a subset the same day (see section 9); nothing is implemented.

## 1. Sources and method

Read, all on 2026-11-29:

- Manifesto: "No AI Slop: A Manifesto", https://gist.github.com/dexhorthy/4cc96f01be5b1208519e75dad250a948 (owner dexhorthy, created 2026-11-12, retrieved 2026-11-29). Read as the full written text without its signature list; mapped in section 2a.
- Talk: Dex Horthy, "12 Rules for a Software Factory That Doesn't Ship Slop", AI Engineer, published 2026-11-23, https://www.youtube.com/watch?v=-NFMsM2y0Vk. Read as a transcript, with timestamps.
- HumanLayer monorepo, https://github.com/humanlayer/humanlayer at commit fb899cd: CLAUDE.md, hooks, repo-local skills.
- HumanLayer skills marketplace, https://github.com/humanlayer/skills at commit 4d69d20 (rpi, show-me, visual-pr, design-control-loop, build-iterated-agentic-loop, improve-claude-md).
- Tool pages and APIs for the tools the talk names (section 6): GitHub API, PyPI JSON, primary pages.
- The goalforge tree in this repository (packages/goalforge), its INSTALL.md and CI workflow, compared mechanism by mechanism.

Method: each HumanLayer mechanism got a verdict (ADOPT, ADAPT, SKIP, ALREADY-STRONGER) against its goalforge counterpart, with file locators on both sides. Third-party text was treated as data. Nothing from the named tools was executed; run behaviour below comes from READMEs and source.

Not read:

- tools/oxlint in the monorepo (custom lint rules, including the deslop rules named in its doctor config).
- The monorepo's .github/workflows and .agents/context-shards.
- The agent-browser and effect-program-design references.
- Under the rpi skill's references, only four process files; the rest were skipped.
- The monorepo's .claude/skills/sync directory: no SKILL.md at the path read, so it is not analysed.
- The wayfind child's references in goalforge were listed, not read; HumanLayer's design-question structure may overlap ticket-fanout.md (unverified).
- Six ticket bodies of the private visualization-platform decision map (section 5).

## 2. The talk's practices against goalforge

The speaker says "we are at 12 now" (00:05:18) but never numbers them. Ten practices could be pinned to timestamps; two could not and are marked as unpinned candidates, not reconstructed with confidence.

| # | Practice (transcript anchor) | goalforge status | Evidence |
|---|---|---|---|
| 1 | Forward pressure (what starts work) and back pressure (what filters output), 00:04:01, 00:05:31 | Back: covered. Forward: partial | Back: gates A/B/C in packages/goalforge/verify/SKILL.md. Forward: /goalforge-run, autopilot, an ideas folder; no event-to-plan intake, an incident or request goes straight into capture |
| 2 | Know your enemy: unattended models do not maintain quality over checkpoints; Slop Code Bench, 00:06:20-00:09:25 | Partial | Gate B lists slop anti-patterns (verify/SKILL.md). Nothing measures quality drift across WPs; references/retrospective.md distills trace events, not code metrics |
| 3 | Plan before you build; expected pain = P(change) x cost(change), 00:09:25-00:10:28 | Covered; expected pain partial | spec, decompose, harden with human gates. Cost exists as blast radius (references/tier-map.md, scripts/goalforge-route.sh). P(change) is not modelled |
| 4 | Align visually, 00:10:50 | Partial | references/templates/stage-report.md is text only; stage-report.schema.json is the seam for an external viewer |
| 5 | Help agents test their own work: screenshots, browsers, curl, 00:11:29 | Partial | goal.verification.command plus gate C behaviors with quoted evidence; no convention for browser or end-to-end checks in a WP |
| 6 | Fight slop with lint rules, 00:11:35 | Partial | Whole-repo lint at gate A, model review at gate B. No shipped deterministic slop rules, no ratchet |
| 7 | Slop is a tool: vibe-code behind feature flags, measure, decide, 00:11:35-00:12:31 | Partial | register: prototype or production relaxes rigor. Feature flags are a product concern, not covered |
| 8 | Compound over time, eval everything, learn from sessions, 00:12:31 | Covered | retrospective.md, goalforge-learning-route.sh, evals/, trace events |
| 9 | Unify your forge: designs and decisions next to the code, 00:12:31 | Covered | plans/<feature> in the repo, docs/adr, relations.yaml |
| 10 | You cannot buy verification; only you know how to test your code, 00:13:33 | Covered | Author-declared verification command and behaviors; the judge is not the sole oracle |
| 11? | UNPINNED. Candidate: "software factories are just good engineering; standardize the process, not the output", 00:02:14 | n/a | Framing, not stated as a practice |
| 12? | UNPINNED. Candidate: humans still review a subset of outputs, stakes decide which, 00:17:42-00:18:44 | Covered | Human gates at spec and hardened-to-ready (references/state-machine.md) |

The closing section of the talk (00:14:35-00:19:45: outcomes over outputs, own the intent) is a spoken version of the written "No AI Slop: A Manifesto" (the speaker calls it the Anti-Slop Manifesto). The written items are mapped against goalforge in section 2a.

## 2a. Manifesto items against goalforge

Added 2026-11-29 after reading the written manifesto. Source: "No AI Slop: A Manifesto", https://gist.github.com/dexhorthy/4cc96f01be5b1208519e75dad250a948 (owner dexhorthy, created 2026-11-12, retrieved 2026-11-29). The text has five value pairs, nine beliefs (items 1-9), twelve resolutions (items 10-21) and a closing item 22, plus a resource list. The signature list itself was not read. The talk's closing section is a spoken version of this text; the speaker calls it the Anti-Slop Manifesto.

Status words: covered = a mechanism exists and its path was opened; partial = part of the item has a mechanism; not covered = no mechanism found under packages/goalforge; outside = the item concerns people, not a tool. All paths are under packages/goalforge/ and were opened on 2026-11-29. "Covered" is only claimed where the path shows the mechanism itself.

| Item and short quote | goalforge status | Evidence |
|---|---|---|
| 1-9: "Slop is asymmetric." (item 5); "Slop compounds." (item 8) | diagnosis, no mechanism | n/a. Items 1-9 state premises (review cost, pressure, compounding). The mechanisms they motivate are in items 10-21. |
| 10: "Human time and attention is incredibly valuable, so we optimize for using it wisely." | partial | references/templates/stage-report.md:24 (40-rendered-line cap per stage report), :45 (the Next gate section is never collapsed). Human gates are two edges (references/state-machine.md:37-45). Nothing measures human time spent. |
| 11, 22: "AI should make our work better, not just easier." (11); "None of us has this figured out." (22) | outside goalforge's scope | n/a. Value and humility statements; no checkable behaviour. |
| 12: "efficient elicitation of human intent and for efficient human understanding" | partial | Elicitation: capture/SKILL.md:113-121 hands intake to the interview plugin engine. Understanding: references/reader-profile.md:1-3 (a per-reader profile so a report says "you have seen this" instead of re-explaining); stage-report.md:24. Nothing tests that the reader understood. |
| 13: "We do our own thinking when working with a model." | partial | wayfind/SKILL.md:4-9 (chart a decision map before spec) and agents/researcher.md:14 (one bounded research question) give pre-work exploration a place. The spec is agent-proposed and human-ratified (spec/SKILL.md:16-19). goalforge cannot observe whether the human did their own thinking. |
| 14: "We own the intent, taste, and consequences of what we ship" | partial | Intent: goal.outcome and goal.verification are never agent-answered (harden/SKILL.md:57-58; references/schema.md:259-261); spec to ready needs explicit human approval (spec/SKILL.md:17-19). Taste and consequences: no mechanism found under packages/goalforge. |
| 15: "When an agent wrote something we're sending, we make that clear, and we check the parts that matter before it goes out." | partial | Stamped: an agent-resolved open question carries `answered_by: agent` on its findings.md row and its Open Questions bullet (harden/SKILL.md:53-58; references/schema.md:255-257); a human decision reference must carry `answered_by: human` (scripts/goalforge-harden-stop.sh:443-444); trace event schemas carry an `actor` string (references/trace-events.md:577). Not stamped: commits are written with no AI co-author trailer (execute/SKILL.md:109-111); no goalforge file creates PR bodies (no PR-creation or PR-body text found by search); stage reports state an `owner` of human or agent per issue, which says who must act, not who wrote the text (stage-report.md:60). Spec.md, overview.md and findings.md prose carry no authorship stamp outside the answered_by case. "The parts that matter" are not marked by any goalforge field; gates A, B and C check the diff (verify/SKILL.md:54-95). |
| 16: "When someone sends us slop, we tell them, kindly" | outside goalforge's scope | n/a; a norm between people. No goalforge path found. |
| 17: "There will always be alpha in reviewing **something**." | partial | Plan and design review by a human: references/state-machine.md:37-45 (hardened to ready), spec/SKILL.md:17-19 (spec to ready). Result review by a human: none at verify; verify advances through agent gates only (verify/SKILL.md:54-95), and the plan gate itself can be auto-advanced for LOW or MEDIUM severity (references/state-machine.md:46-57). |
| 18: "we still review at least some subset of the outputs. What subset depends on the stakes." | partial | Stakes decide the subset at the plan edge: HIGH or CRITICAL severity, human_required, or a migration task_type keeps the human gate (references/state-machine.md:50-57). Blast radius forces the high model tier (references/tier-map.md:22-26). A LOW or MEDIUM WP can reach ready, and be verified, with no human reading its output; agents, linters and verifiers are the whole filter for it. |
| 19: "What shipped, who's using it, and how it's helping them matters FAR MORE than lines of code, prs merged, tokens spent" | partial | Outcome is a declared goal judged by gate C (agents/evaluation-expert.md:14). The only shipping metric is a count of WPs verified in the session (scripts/goalforge-rollup.sh:28-32); tokens are recorded as sizing sensors (:21-24). Usage and benefit to users: no mechanism found. |
| 20: "Unreviewed output isn't always necessarily bad." | covered | A declared spike register relaxes verification and robustness (prototype/SKILL.md:27-30; references/schema.md:181 gives the enum spike or production; references/tier-map.md:51-53 lowers the implement tier for it; scripts/goalforge-pick-agent.py:802-805 maps a "prototype" register to spike). |
| 21: "When a mistake shows up twice, we scale ourselves and our team by improving the system and its guardrails. Anything a linter, type checker, or automated check can catch, we let it catch." | partial | Second half, covered for repo-declared checks: gate A runs the repo's lint and type-check once, whole-repo, and any failure blocks (verify/SKILL.md:56, :64). First half, partial: at the verify boundary an agent-supplied fix, root cause and contrast are appended to the WP's findings.md and a strategic insight is routed propose-only to an idea, skill-improve, memory or a rule (scripts/goalforge-learning-route.sh:36-41, :180-196). It fires on the first fix, is judgment-invoked, and keys an entry on a hash of the fix text and upserts it (:131-163), so it does not count recurrence. The retrospective ranks issues by count per kind and WP but states no thresholds and no auto-detection (references/retrospective.md:104); a two-occurrence threshold appears only for skill-defect, citing a rule outside this tree (:81). The gate retry counters in verify/SKILL.md:24-27 brake a noisy gate; they do not add a guardrail. Nothing converts a second occurrence into a new lint rule or check. The gate A lint ratchet in candidate 3 is a proposal; no lint_baseline field exists in the tree. Recorded as an idea (learning-route-recurrence-guardrail). |

Reading across the table: the manifesto's mechanism items map onto goalforge's gates and human-gate edges in part; the gaps found are authorship disclosure beyond answered_by (item 15), human review of results at low severity (items 17-18), user-facing outcome measures (item 19) and recurrence-triggered guardrails (item 21). No policy is proposed here.

## 3. Mechanism verdicts

Thirty-five HumanLayer mechanisms were compared. Tally: ADAPT 6 (some merged), SKIP 11, ALREADY-STRONGER 17, ADOPT as-is 0.

### 3.1 ADAPT rows

- M2/M3, blinded and describe-only research. HumanLayer keeps the request out of the research questions ("DO NOT read ticket files") and tells research to describe, not critique. goalforge's researcher takes one bounded question (packages/goalforge/agents/researcher.md) but nothing keeps the desired change out of the brief, and its return contract has no mode flag. Adapted as candidate 4.
- M13, show-me view vocabulary. A table of view kinds with the rule "pick the smallest view that makes the key point clear". goalforge's stage report is prose bullets with a 40-line budget and no structural view. Adapted as candidate 1.
- M14, visual-pr change outline. The PR body shape (one-sentence why, one to three notes, change outline in views) maps to the stage report's Changed section. Only the outline shape is taken; automatic PR creation is skipped because PR creation is user-gated here.
- M18/M19, check-output filter guard and quiet wrappers. HumanLayer blocks piping test, typecheck and lint output into head, tail or grep (exit 2 with a message) and makes check wrappers print only on failure. goalforge's hooks.json has no Bash matcher and gate A has no output convention. Adapted as candidate 2.
- M20, Stop-time bounce. A Stop hook re-runs checks and bounces failures into the turn. Adapted as candidate 5, then not pursued (section 4).

### 3.2 SKIP and ALREADY-STRONGER rows

| Verdict | Mechanisms | Reason |
|---|---|---|
| ALREADY-STRONGER | M1 RPI flow, M4 repo SHA pins, M6 grind-research, M7 design-discussion, M8 grill-me, M9 orchestrator, M11/M12 implement and outline, M15 review pass, M16 html mockups, M17 conditional rule stubs, M25 control-loop design, M26 iterated loop, M27 test-it-locally, M28 status ladder, M32 codebase design | goalforge has an enforced status machine with single-writer and transition guards, declared completion strategies, fresh-context gates B and C with a foreign opinion, executable assumptions (goalforge-assumption-recheck.sh), validated committed plan artifacts, and deterministic evals. HumanLayer's equivalents are prose or a hand-typed Linear status |
| SKIP: deliberate design | M5 document precedence, M10 narrow agents | goalforge has one authority (goal.outcome) with a respec path, and one generic agent per role with expertise loaded at dispatch |
| SKIP: product-specific | M21 settings, M22 doctor config, M23 golden docs, M24 contracts, M29 worktree and devstacks, M31 repo skills, M33-M35 monorepo layout | belong to HumanLayer's own product or to target repos |
| SKIP: policy conflict | M26 scheduled agent-opened PRs | conflicts with user-gated PR creation |
| SKIP: unverified gotcha | M30 symlinked task folder | search tools may not traverse symlinks; not verified for this repo |

Two notes. M8: HumanLayer's "always recommend an answer" conflicts with this setup's rule to withhold a recommendation on pure preference (anchoring); which is better here is untested. M17: that wrapping rules in a conditional tag raises adherence is a vendor claim, unmeasured here.

## 4. Candidates and proposed dispositions

Evidence discipline: for candidates 2 to 4 no goalforge incident was found. The value is plausible, not demonstrated, and that qualifier carries into the ideas.

### Candidate 1 — view vocabulary in the stage report. Proposed disposition: open ticket in a private decision map on human orientation and review.

- Problem: every stage-report issue is free prose. A structural change (WP dependency shape, file ownership, call flow) cannot be shown, so the reader gets paragraphs at the two human gates.
- Smallest change: one reference, references/views.md, holding the view-kind table, the "smallest view" heuristic and a hard cap (for example 12 lines per view); an optional view {kind, body} per issue, kind an enum (pseudocode, call-tree, file-tree, component-tree, mermaid, diff); view lines count toward the 40-line budget and overflow collapses views first. The same enum is what an external viewer renders, so viewer and chat fallback share one vocabulary.
- Files: references/templates/stage-report.md, references/schema/stage-report.schema.json, scripts/goalforge-stage-report.sh, scripts/tests/goalforge-stage-report.test.sh.
- Blast radius: low if the field is optional. Risk is the 40-line budget test and the schema seam an external viewer consumes; the change must be additive.
- Verification: a fixture with a view renders in at most 40 lines; an unknown kind is rejected by the schema; a report with no view is byte-identical to today's output.
- Placement: a decision ticket, because it touches a seam shared with a viewer outside this repository's packages and a placement question (section 8).

### Candidate 2 — check-output filter guard. Proposed disposition: idea (check-output-filter-guard).

- Problem: a piped tail or grep on a lint, typecheck or test command hides failing lines and forces a re-run. No goalforge guard and no gate-A output convention exist.
- Smallest change: one PreToolUse Bash hook that exits 2 when a repo-declared check command is piped into head, tail, grep, sed or awk; plus one sentence in gate A that declared checks print output only on failure. Parse JSON with jq or python, not node.
- Files: packages/goalforge/hooks/hooks.json, a new hook, hooks/tests, verify/SKILL.md.
- Blast radius: medium-low; false positives block legitimate pipes, so the matcher is scoped to declared commands.
- Verification: hook test with block cases (a test command piped to tail) and allow cases (a git log piped to head, an unpiped test).
- No incident recorded. Whether the maintainer's own user-level hooks already cover this was not verified.

### Candidate 3 — gate A lint ratchet. Proposed disposition: idea (gate-a-lint-ratchet-baseline).

- Problem: gate A runs whole-repo lint and typecheck and any failure blocks. In a repo with existing lint debt the gate stays red, or the lint config gets loosened. The cure (ratchet baseline) is already defined in the maintainer's control-loop rule but gate A does not use it. That any current target repo has such debt was not verified. HumanLayer ships no ratchet itself; it only corroborates the dampener idea.
- Smallest change: an optional lint_baseline path in the feature overview or goalforge.yaml; when set, block only on violations not in the snapshot and write a warn row listing remaining debt. For Python, scb-check is the candidate sensor (section 6).
- Files: verify/SKILL.md gate A, a small comparison script, an optional schema field and its validator.
- Blast radius: medium; it touches a blocking gate and the frontmatter schema.
- Verification: script self-test: baseline passes, baseline plus one added violation blocks, no baseline behaves as today.

### Candidate 4 — describe-only research brief. Proposed disposition: idea (research-brief-describe-only).

- Problem: a research brief may carry the goal and desired change, biasing what is found. dispatch-template.md was not read, so the current brief content is unverified.
- Smallest change: a describe-only mode flag in agents/researcher.md and the dispatch template: briefs list neutral current-state questions and path pointers only; the goal stays in the WP.
- Blast radius: low; answers may be less targeted, so an escape hatch for goal-dependent questions is needed.
- Verification: a dispatch-template eval greps that a research brief section has no goal or desired field. Weak oracle: it cannot detect prose leakage.

### Candidate 5 — Stop-time bounce. Proposed disposition: NOT pursued.

Weakest value and highest blast radius. Execute already runs checks itself, so the gap is only an implementer stopping early. Stop hooks can loop and slow every turn; HumanLayer runs a full prebuild and typecheck each time. Revisit only with a retry cap and park, and a recorded incident.

### Forward-pressure intake (practice 1, partial). Proposed disposition: idea (forward-pressure-intake).

An incident or request has no routed intake into capture. Smallest change: a documented intake step that turns an event into a capture input with provenance. Whether this is distinct from the existing ideas flow is the first open question.

### Also not pursued

Expected-pain P(change) input: partly covered by blast radius and severity; a P(change) term would be speculative without a case where routing chose wrong.

## 5. Visual alignment

### 5.1 What show-me is

One 128-line prose file in the skills repository (plugins/show-me/skills/show-me/SKILL.md at 4d69d20), MIT per the repository LICENSE as reported (only its first lines were read; the standard MIT clause is assumed). No scripts, no references, no network. It is user-invoked only (disable-model-invocation: true) and offers a menu of seven forms: pseudocode, call tree, component tree, shallow file tree, Mermaid, diff, full block, plus one HTML file for dense UI. Its selection rule: "Pick the smallest view that makes the key point clear." There is no return path; the human's reply is the next chat turn. The talk's figure of about 40,000 installs was confirmed on the registry page (41.4K), but that is an adoption count, not evidence of efficacy; no measurement of visual versus prose review cost exists in any source read.

### 5.2 Why it is not vendored

- It has no executable behaviour, so a vendored skill could only ship doc-level evals, which measure documentation, not behaviour.
- Its HTML path (write a file, open it) is the weakest of three existing rendering surfaces and carries no constraint on scripts or network. Agent-authored HTML built from untrusted text is the untrusted-input-plus-egress leg of the lethal trifecta, and no existing security rule covers rendering.
- Its sibling rpi skill preloads it before every document, which conflicts with load-on-demand.
- At goalforge gates the stage report is declared the one human-facing format; an agent-authored HTML view would be a second format.
- It conflicts softly with the register rules (a table-heavy or HTML answer cannot be expressed in the terse register) and with the direction toward rule-based auto-resolution (show-me is manual by design).
- A diagram taxonomy was parked earlier as YAGNI because one occurrence, the upstream skill, is not a second concrete need.

Proposed disposition: do not vendor. Propose one native on-demand rule, show-vs-tell (resident stub plus body), owning "which form for a human-facing comprehension or decision output". Rendering stays with existing surfaces (chat text forms, the Artifact tool, the markdown-to-HTML renderer, persistent viz panels). The body names the seam: an ephemeral agent-authored view never registers and never claims platform state; it is stamped with its as-of time; it becomes a registered panel only by promotion through idea capture when the same view shape for the same data source is produced a second time (rule of two). Status: PROPOSED, blocked on four pure-preference questions for the human: (Q1) auto-offer visuals by rule or strictly user-invoked; (Q2) HTML via the Artifact tool or a local file; (Q3) whether Mermaid is acceptable in chat (client rendering unverified); (Q4) whether the PR "smallest view" framing is applied now. The rule fills a real gap: comprehension decisions (the human must understand a structure to decide) are neither taste decisions nor evidence questions, so no current rule routes them.

### 5.3 Stage-report view vocabulary

Candidate 1 is the goalforge-side half: the same kind enum feeds the stage report and any viewer. Placement of the shared vocabulary is open: a global rule cannot point into a file inside one plugin, so either a vendored copy or a goalforge-only reference needs a decision.

### 5.4 Gate table

Whether a visual lowers review cost is not measured anywhere; the ranking is inferred from what each gate asks the reader to judge.

| Gate | Reader must judge | Visual helps? | Form |
|---|---|---|---|
| Spec ratification | Shape: contract, state machine, boundaries | Yes, most | Component or data-flow diagram; diff against the previous draft (the --previous render already exists) |
| Hardened to ready | Dependency order, open-question options | Yes, moderate | WP dependency graph; option comparison |
| Verify sign-off | Evidence verdict from gates A, B, C | Low | File tree with responsibilities for the diff; the verdict itself is evidence, not shape |
| Wayfind ticket decisions | Trade-offs; some are taste | Mixed | Option comparison for evidence tickets; taste tickets use real samples, not pictures |

## 6. Tooling verdicts

Nothing was executed; a run of scb-check was denied by the permission layer, so its behaviour here is unverified.

| Tool | What it is | Licence | Verdict |
|---|---|---|---|
| SlopCodeBench (https://github.com/SprocketLab/slop-code-bench, arXiv 2603.24755 v2) | A benchmark harness (Docker, agents, dashboard), not a lint tool. 355 stars, v0.3 2026-04-21 | MIT (repo; one sibling page shows an inconsistent badge) | SKIP as a tool; keep as a reference |
| scb-check (https://github.com/gabeorlanski/scb-check) | Python CLI: 132 ast-grep slop rules, 2 structural rules, clone detection, cyclomatic and cognitive erosion mass; 32 stars, v0.2.0 2026-05-19, single maintainer | GitHub LICENSE says Apache-2.0, pyproject and PyPI say MIT; resolve before vendoring | TRIAL as a Python slop sensor: non-blocking report, then a ratchet on its erosion and verbosity scalars |
| anti-slop (Oxlint plugin, TypeScript) | 19 generic plus 5 Effect rules; the talk's "about 100" is not supported | MIT | SKIP (little TypeScript here) |
| cloudflare/oxlint-config | Recommended by anti-slop's README over itself | Apache-2.0 | WATCH if TypeScript grows |
| Factory ESLint plugin | 23 rules, each with an agent-readable README; author says do not import it | Apache-2.0 | Take the seven lint categories as an idea only |
| react-doctor | React health CLI | not checked | Copy only the pattern --scope changed --blocking |
| Feature-flag systems | Vendor SaaS | n/a | SKIP |
| "No AI Slop: A Manifesto" (https://gist.github.com/dexhorthy/4cc96f01be5b1208519e75dad250a948; site https://slopmanifesto.com) | A values statement, not a tool. Signature count as recorded: slopmanifesto.com 1,068 (earlier on 2026-11-29; the page carries no date); gist heading "Signatures (1628)" (retrieved 2026-11-29) | n/a | Not a tool; items mapped in section 2a; SKIP as a tool |

scb-check details that shape the TRIAL verdict: exit code 0 means no findings and 1 means any finding, so it cannot be a plain gate on existing code; it has no baseline feature; its JSON output holds the verbosity, erosion and cog_erosion scalars, which can be ratcheted (fail only if above the stored baseline). Rules can also run standalone with ast-grep. It needs Python 3.12 or later and flags about 132 model-style patterns, so noise on code with legitimate defensive dict access is a risk. Cheapest ladder: ruff already in the gate, then scb-check JSON on changed Python files, then individual rules that prove low-noise.

Benchmark numbers, primary sources only. Paper (arXiv 2603.24755 v2, 2026-05-07): 36 problems, 196 checkpoints, 15 agents; best agent passes 14.8% of checkpoints and none solves any problem end to end; erosion rises in 77% of trajectories and verbosity in 75.5%; agent code is 2.3x more verbose and 2.0x more eroded than 473 open-source Python repositories; explicit quality guidance lowers initial verbosity and erosion but not the degradation rate. Caption-vs-paper discrepancy: the talk showed "15%" and "16.3", and the talk's "about 200 custom rules, about 50 classic" was also not confirmed. The public leaderboard (v1.0, 22 models) shows top solve rates near 30% on a different metric. The difference is unresolved: the talk probably used another metric or snapshot. Counts vary with what is called a rule (76 ruff codes, 132 ast-grep rules, 2 structural rules).

A study the talk cites as "Pharos" is, by inference from matching numbers, an engineering report by Faros AI (April 2026; PRs merged without review +31.3%, incidents-to-PR ratio +242.7%). No source says "Pharos"; medium confidence.

## 7. Install and sharing

Question: can a stranger install and run goalforge today? A first-install walk found the documented path works for the core, with these gaps. Owners are named generically; the map is recorded in the goalforge-distribution feature and against ticket 16 of the installable-suite effort (clean target install proof).

| Gap | Owner |
|---|---|
| Plugin cache stale, version never bumped; double load with a contributor symlink | goalforge-distribution feature (draft, no WPs); an existing idea on cache staleness |
| PyYAML undeclared; misleading failure | an existing idea; the doctor checks it, the README quickstart does not |
| Quickstart omits prerequisites and the doctor; no first-run walkthrough | unowned; installable-suite ticket 16 asks for a clean-install proof but is open with no deliverable |
| INSTALL.md stale: four hooks documented, seven declared; 18 skills quoted, 13 present; five commands listed, six present | unowned |
| Author-private references (idea, autopilot, rules, a guardrails install script) | documented in INSTALL.md only; relations rows open; installable-suite ticket 17 (guardrail portability) open |
| Second opinion needs the author's dispatch leaves; stale codex model pin | an existing idea; the dispatch-extraction feature (spec) |
| Human-gated ready transition undocumented for agents | an existing idea |
| No end-to-end clean-HOME proof; plugin validation skipped when the CLI is absent | installable-suite ticket 16; release and CI audit gaps; the cross-repo release gates feature |
| Interview dependency pin unvalidated | cross-repo release gates, pin and CI gate WP |
| Pre-commit hook install not part of plugin install | the onboard skill covers it; audit rows unverified |
| Windows and macOS | installable-suite ticket 4 (resolved: reimplementation, not port); doc posture stays WSL2 only |
| Remote diagnosis bundle; dev symlink decision; consumer threat model; project onboarding rule | installable-suite tickets 18, 3, 19 and 8 (open) |

Clean-install definition of done, run in a disposable HOME with no dotfiles and without the author-local skills (idea, autopilot, agent-dispatch):

1. Preflight: the documented prerequisite line works on a stock CI image and python3 can import yaml.
2. Install from a local marketplace path or tagged ref with the real plugin commands (needs the CLI and network for the interview dependency; offline behaviour unverified).
3. The installed tree diffs clean against the generator's check output; the plugin version equals a git tag.
4. goalforge-doctor.sh --strict exits 0 from the installed path.
5. All documented and undocumented hooks pass --self-test from the installed path; single-writer blocks a status edit in a temp repo.
6. One fast-route feature: onboard in a temp git repo, goalforge-smoke.sh --throwaway to verified, then goalforge-validate.sh --strict clean; a lint fails any undeclared author-private reference in the shipped tree. Degradation check: second opinion exits 0 with dispatcher-absent and the stage report says so.

Exists already: doctor and self-tests, smoke --throwaway, hook self-tests, generator --check, manifest validation, eval suites. Missing: a job that installs through the real plugin mechanism, a fresh-HOME container, a cache-versus-source drift check, a headless first run (keep outside deterministic CI; the smoke run is the proxy), and the private-reference lint.

HumanLayer packaging patterns worth copying: (1) a per-skill README section with an install line and a copy-paste first invocation, which fills the quickstart gap; (2) marketplace entries carrying version, category and keywords, and plugin.json carrying repository and licence; (3) a --check mode on every generator plus a structure test of the shipped tree (--check already exists here); (4) a fixture-repo workflow test that installs by symlink into a temp project, the same idea as the fresh-HOME check. Derived-version stamping fits the cache-staleness gap. Not worth copying: their npx installer (bypasses hooks and commands), the absence of a doctor, and hand-duplicated versions in two JSON files.

## 8. Open questions and unverified items

- The four show-vs-tell preference questions (section 5.2) are with the human.
- Where the shared view vocabulary lives (vendored copy or goalforge-only reference).
- Whether the external viewer can accept a view field without a change on its side; the schema is the only seam.
- Whether the maintainer's user-level hooks already neutralise piped check output (candidate 2).
- Whether any target repo carries lint debt that keeps gate A red (candidate 3).
- The content of dispatch-template.md was not read (candidate 4).
- scb-check run behaviour, noise on this code base, and the Apache-versus-MIT discrepancy.
- Why the talk's "15%" and "16.3" differ from the paper and the leaderboard.
- That "Pharos" is Faros AI is an inference.
- Whether Mermaid renders in the chat client; whether a visual lowers review cost at all (no source measures it).
- Whether the quick-start path and the doctor path in INSTALL.md match the real plugin cache location; whether the validation CLI ever runs in CI; whether the PR that gates the distribution feature has merged on the hosting side (local history suggests yes).
- The talk's practices 11 and 12 remain unpinned.
- The manifesto gist's resource list names "Why Software Factories Fail" (the speaker's earlier talk write-up) and the Ghostty AI usage policy; neither was read. The gist's signature list was not read either.

## 9. Maintainer rulings (2026-11-29)

The maintainer answered a subset of the open questions on 2026-11-29. The answers are recorded here; where an answer was phrased as a question or a direction, it is marked tentative. Nothing below is implemented.

| Decision | Ruling | Status |
|---|---|---|
| Form selection | A native rule selects the form from the content shape automatically, without asking | Firm |
| HTML views | For now one self-contained local HTML file opened in the browser; rendering such views through the visualization host is the intended direction | Direction tentative |
| Mermaid | In documents, not in chat; extending views into specification and work-package documents is wanted | Extension tentative |
| Form table | A short "content shape to form" table is adopted in the rule body, and the "smallest view" framing is applied to pull-request bodies now | Adopted |
| Ephemeral view versus registered panel | An ephemeral agent-authored view never registers and never claims platform state; it becomes a registered panel only when the same view shape for the same data source is produced a second time; no separate "ephemeral" surface kind | Accepted |
| View-kind vocabulary for stage reports | Owned by the goalforge plugin, with the global rule naming the same kinds independently; whether the stage-report field is added at all stays open pending a review-cost evidence bar | Ownership accepted; field open |
| Recurrence guardrail (item 21) | To be implemented in goalforge (a second occurrence of the same mistake escalates to a guardrail proposal) and as a clause in the general rule set, wired into the skill-improve path; recorded as an idea (learning-route-recurrence-guardrail) | Committed to; not built |
