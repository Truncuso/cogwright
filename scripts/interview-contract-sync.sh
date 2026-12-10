#!/usr/bin/env bash
# interview-contract-sync.sh — MACHINE-LOCAL fixture-vs-installed check.
#
# Asserts that scripts/lint-baselines/interview-contract-enum.txt (the vendored
# pin that ci-lints.sh check C1 reads) still equals the frozen
# `HANDOFF_SUGGESTION` enum of the INSTALLED interview plugin on THIS machine.
#
# THIS SCRIPT IS NOT A CI CHECK AND MUST NEVER BECOME ONE (D8-wp13). Do not add
# it to scripts/ci-lints.sh, and never run it in .github/workflows/ against a real
# install as a gate. Its hermetic test (scripts/tests/interview-contract-sync.test.sh)
# does run in CI, against a fake HOME: that checks how the script resolves the
# installed copy, not any machine's state. The reason is a split between two
# different claims:
#
#   "the frozen enum is the five members we think it is"
#       -> a property of REPO BYTES. CI-enforceable. Lives in ci-lints.sh, check
#          C1 of the `interview-contract` section, over the vendored fixture.
#
#   "the INSTALLED interview plugin still matches that fixture"
#       -> a property of a MACHINE. NOT CI-enforceable: the Validate Plugins
#          runner (.github/workflows/validate-plugins.yml, ubuntu-latest) has no
#          Claude install and therefore no ~/.claude/plugins/cache. Wiring this
#          read into the gate has only two branches and both are wrong — a hard
#          failure turns the workflow red on every push and PR forever, and a
#          WARN-skip is taken on 100% of CI runs, making the check
#          green-by-construction. Hence: this script, run by a human on a
#          machine that actually has the plugin.
#
# Precedent for the shape: scripts/discovery-probe.sh — repo-tracked, reads
# $HOME, carries an env override for its root, invoked by no workflow step.
#
# Overrides:
#   INTERVIEW_SIGNALS_CONTRACT  path to a signals-contract.md (skips the manifest)
#   IC_ENUM_FIXTURE             path to the vendored fixture
#
# Exit 0 = fixture equals the installed contract.
# Exit 1 = drift, or the interview plugin is not installed on this machine.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

FIXTURE="${IC_ENUM_FIXTURE:-$REPO_ROOT/scripts/lint-baselines/interview-contract-enum.txt}"

# The INSTALLED copy is the one Claude Code's install manifest names, never a
# pinned version directory (the check would stop seeing the contract the day the
# plugin is upgraded, which is exactly when it needs to fire) and never a cache
# glob: the cache keeps old and orphaned directories (e.g. `5673955567ae-988f05da`),
# and `sort -V` ranks a 12-digit SHA prefix above any semver, so a glob read an
# orphan. The user-scope install wins over a project-scope one.
# Regression test: scripts/tests/interview-contract-sync.test.sh.
MANIFEST="$HOME/.claude/plugins/installed_plugins.json"
install_path=""
if [ -z "${INTERVIEW_SIGNALS_CONTRACT:-}" ] && [ -f "$MANIFEST" ]; then
  if ! command -v jq >/dev/null 2>&1; then
    printf 'interview-contract-sync: jq is required to read %s\n' "$MANIFEST" >&2
    exit 1
  fi
  if ! install_path="$(jq -r '(.plugins["interview@cogwright"] // []) as $e
      | ([$e[] | select(.scope == "user")] + $e)[0].installPath // empty' "$MANIFEST" 2>&1)"; then
    printf 'interview-contract-sync: cannot read %s: %s\n' "$MANIFEST" "$install_path" >&2
    exit 1
  fi
fi
contract="${INTERVIEW_SIGNALS_CONTRACT:-${install_path:+$install_path/references/signals-contract.md}}"

if [ -n "$install_path" ] && [ -z "${INTERVIEW_SIGNALS_CONTRACT:-}" ] && [ ! -f "$contract" ]; then
  printf 'interview-contract-sync: the install manifest names %s,\n' "$install_path" >&2
  printf '  but %s is missing. The install is broken: reinstall interview@cogwright.\n' "$contract" >&2
  exit 1
fi

if [ -z "$contract" ] || [ ! -f "$contract" ]; then
  printf 'interview-contract-sync: the interview plugin is not installed on this machine.\n' >&2
  printf '  looked for: interview@cogwright in %s, then references/signals-contract.md under its installPath\n' "$MANIFEST" >&2
  printf '  This script is FOR machines that have it. Its absence on a CI runner is\n' >&2
  printf '  by design and is not a failure there — CI never checks a real install with it.\n' >&2
  exit 1
fi

if [ ! -f "$FIXTURE" ]; then
  printf 'interview-contract-sync: vendored enum fixture missing: %s\n' "$FIXTURE" >&2
  exit 1
fi

# Same extraction the ci-lints C1 check uses: strip `#` comments and blank
# lines, sort under LC_ALL=C, join with single spaces.
fixture_set="$(grep -v '^[[:space:]]*#' "$FIXTURE" | grep -v '^[[:space:]]*$' \
               | LC_ALL=C sort | tr '\n' ' ')"
fixture_set="${fixture_set% }"

# Installed set: column 1 of the `## Frozen ... enum` table, backticks stripped.
installed_set="$(awk '
  /^## Frozen .*enum/ {f=1; next}
  f && /^## / {f=0}
  f && /^\| `/ {
    line=$0
    sub(/^\|[[:space:]]*`/, "", line)
    sub(/`.*$/, "", line)
    if (line != "") print line
  }
' "$contract" | LC_ALL=C sort | tr '\n' ' ')"
installed_set="${installed_set% }"

if [ -z "$installed_set" ]; then
  printf 'interview-contract-sync: could not extract the frozen enum table from %s\n' "$contract" >&2
  printf '  The upstream document shape changed — re-read it before touching the fixture.\n' >&2
  exit 1
fi

if [ "$fixture_set" != "$installed_set" ]; then
  printf 'interview-contract-sync: DRIFT between the vendored fixture and the installed contract\n' >&2
  printf '  contract:  %s\n' "$contract" >&2
  printf '  fixture:   %s\n' "$FIXTURE" >&2
  printf '  installed: %s\n' "$installed_set" >&2
  printf '  vendored:  %s\n' "$fixture_set" >&2
  printf '  The fixture is a VENDORED PIN: update it in a deliberate, reviewed edit\n' >&2
  printf '  that adopts the upstream change, together with IC_ENUM_EXPECTED in\n' >&2
  printf '  scripts/ci-lints.sh. Never auto-sync it — a pin that rewrites itself to\n' >&2
  printf '  match its input can never go red.\n' >&2
  exit 1
fi

printf 'interview-contract-sync: OK — vendored fixture equals the installed contract\n'
printf '  contract: %s\n' "$contract"
printf '  enum:     %s\n' "$installed_set"
