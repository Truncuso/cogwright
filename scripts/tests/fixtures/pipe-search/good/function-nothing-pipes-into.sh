#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_text() { grep -q -- "$1"; }
has_text word <<<"$x"
echo "$x" | tr 'A-Z' 'a-z'
