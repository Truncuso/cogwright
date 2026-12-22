#!/usr/bin/env bash
# goalforge-g3-needed.sh <wp-dir> — the G3 rule (goalforge-working-agreement
# spec C5): does harden run one reviewer on this WP before the build?
#
# Exit 0  run G3: register production (any value but spike, or none) with a
#         severity other than LOW or MEDIUM, or `review: requested`.
# Exit 1  skip G3.
# Exit 2  the WP cannot be read or the script failed: stop, never a skip.
# Reads overview.md frontmatter only; writes nothing.
set -uo pipefail

fail() { echo "goalforge-g3-needed: $*" >&2; exit 2; }

[[ $# -eq 1 ]] || fail "usage: goalforge-g3-needed.sh <wp-dir>"
SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || fail "cannot resolve the script dir"

# Skip needs the printed word: a python3 that fails or prints nothing is exit 2.
verdict="$(python3 - "$SD" "$1/overview.md" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path[0] = sys.argv[1]  # replaces the cwd entry
from pathlib import Path
from goalforge_room import _frontmatter

try:
    fm = _frontmatter(Path(sys.argv[2]))
except StopIteration:
    sys.exit('goalforge-g3-needed: unclosed frontmatter')
except Exception as exc:
    sys.exit(f'goalforge-g3-needed: {exc}')
for key in ('severity', 'register'):
    if fm.get(key) is not None and not isinstance(fm[key], str):
        sys.exit(f'goalforge-g3-needed: {key} is not a string')
if fm.get('review') not in (None, 'requested'):  # a typo must not drop a requested review
    sys.exit("goalforge-g3-needed: review is neither absent nor 'requested'")
skip = fm.get('register') == 'spike' or fm.get('severity') in ('LOW', 'MEDIUM')
print('run' if fm.get('review') == 'requested' or not skip else 'skip')
PY
)" || fail "cannot decide for $1/overview.md"

case "$verdict" in
    run)  exit 0 ;;
    skip) exit 1 ;;
    *)    fail "no verdict from python3 for $1/overview.md" ;;
esac
