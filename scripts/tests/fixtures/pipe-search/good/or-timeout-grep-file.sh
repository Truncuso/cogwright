#!/usr/bin/env bash
set -uo pipefail
f="$1"
[ -s "$f" ] || timeout 5 grep -q word "$f"
