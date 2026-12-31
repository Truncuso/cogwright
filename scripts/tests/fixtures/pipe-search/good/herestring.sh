#!/usr/bin/env bash
set -uo pipefail
x="a word"
grep -q word <<<"$x"
