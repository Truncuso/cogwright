#!/usr/bin/env bash
set -uo pipefail
f="$1"
cat "$f" |& grep -q word
