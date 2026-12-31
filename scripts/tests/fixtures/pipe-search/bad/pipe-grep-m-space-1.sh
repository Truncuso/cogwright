#!/usr/bin/env bash
set -uo pipefail
x="a word"
printf '%s\n' "$x" | grep -m 1 word
