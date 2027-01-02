#!/usr/bin/env bash
set -uo pipefail
f="$1"
grep -q word "$f" \
  || grep -q other "$f"
