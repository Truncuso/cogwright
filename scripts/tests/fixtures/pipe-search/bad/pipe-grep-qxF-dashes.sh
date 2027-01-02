#!/usr/bin/env bash
set -uo pipefail
x="a word"
printf '%s\n' "$x" | grep -qxF -- "a word"
