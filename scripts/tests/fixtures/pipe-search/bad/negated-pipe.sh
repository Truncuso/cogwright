#!/usr/bin/env bash
set -uo pipefail
x="a word"
if ! echo "$x" | grep -q other; then
  echo "not there"
fi
