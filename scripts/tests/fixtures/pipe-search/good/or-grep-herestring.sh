#!/usr/bin/env bash
set -uo pipefail
x="a word"
[ -z "$x" ] || grep -q word <<<"$x"
