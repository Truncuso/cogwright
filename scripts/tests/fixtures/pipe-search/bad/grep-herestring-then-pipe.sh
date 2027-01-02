#!/usr/bin/env bash
set -uo pipefail
x="a word"
grep a <<<"$x" | grep -q word
