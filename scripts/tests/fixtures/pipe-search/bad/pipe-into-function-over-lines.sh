#!/usr/bin/env bash
set -uo pipefail
x="a word"
has_text() {
  grep -q -- "$1"
}

echo "$x" | has_text word
