#!/usr/bin/env bash
set -uo pipefail
f="$1"
[ -s "$f" ] || /usr/bin/grep -q word "$f"
