#!/usr/bin/env bash
set -uo pipefail
f="$1"
x="a word"
echo "$x" | { cat >/dev/null; grep -q word "$f"; }
