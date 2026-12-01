# goalforge — script-invocation gotchas (load-on-demand)

Cross-script footguns hit when driving the scripts by hand. Per-skill edge cases
live in each skill's `references/gotchas.md`.

- **Plans root with feature dirs at its top level (workbench layout).** In
  `cogwright-workbench` the plans root IS the repo root: there is no `plans/`
  subdir and `SDD_PLANS_DIR` is unset. `goalforge-status.sh` and
  `goalforge-validate.sh` default to `<git-root>/plans`; when that dir is
  absent but `<git-root>/*/overview.md` exists they exit 2 and name the fix:
  `export SDD_PLANS_DIR=<root>` or pass the root as the `<plans-dir>` argument.
  (They do not guess: auto-detecting would also treat any repo with a stray
  `*/overview.md` as a plans root.)
- **`goalforge-reader.sh --slug` exits 3 when no reader is configured.** Resolution
  is `GOALFORGE_READER`, then `reader:` in `<repo>/goalforge.yaml`, then the
  local-part of `git config user.email`. A template placeholder local-part
  (`your.email`, `you`, `user`, ...) is ignored, so it never becomes a slug. With
  nothing left, `--slug` prints no slug and says "no reader profile configured"
  plus how to set one. `stage-report` and capture treat exit 3 as `anonymous`;
  `--profile`, `--seen` and `mark-seen` still degrade silently (exit 0, no path).
