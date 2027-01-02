#!/usr/bin/env bash
set -uo pipefail
f="$1"
grep -qE 'word|other' "$f"
