#!/usr/bin/env bash
set -uo pipefail
f="$1"
x="a word"
echo "$x" | LC_ALL=C sort; LC_ALL=C grep -q word "$f"
echo "$x" | timeout 5 cat
timeout 5 grep -q word "$f"
