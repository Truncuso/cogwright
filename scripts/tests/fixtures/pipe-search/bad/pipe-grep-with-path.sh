#!/usr/bin/env bash
set -uo pipefail
x="a word"
echo "$x" | /usr/bin/grep -q word
