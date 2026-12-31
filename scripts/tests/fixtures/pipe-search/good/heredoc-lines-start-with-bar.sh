#!/usr/bin/env bash
set -uo pipefail
f="$1"
cat >"$f" <<'EOF'
| item | state |
|---|---|
| a word | open |
EOF
grep -q word "$f"
grep -q open <<'EOF'
| item | state |
| a word | open |
EOF
