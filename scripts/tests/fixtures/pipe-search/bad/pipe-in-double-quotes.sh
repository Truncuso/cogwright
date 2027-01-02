#!/usr/bin/env bash
set -uo pipefail
x="a word"
condition="echo \"\$x\" | grep -q word"
eval "$condition"
