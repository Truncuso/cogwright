#!/usr/bin/env bash
# goalforge-done-report.test.sh — b3: done-report.md lists every decision and the gate evidence per WP.
# Fixtures under fixtures/decision-log/<case>/ are copied into a mktemp root
# first: goalforge-trace-emit refuses a feature dir under a path named fixtures.
set -uo pipefail

SD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FX="$SD/fixtures/decision-log"
PASS=0; FAIL=0
ok()  { echo "  PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else bad "$label"; fi; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
# stage <case> -> copies the case into $T/<case> and prints the feature dir
stage() { cp -R "$FX/$1" "$T/$1" && echo "$T/$1/feature-x"; }
# count <log> <jq-filter> -> number of rows matching the filter
count() { [[ -f "$1" ]] || { echo 0; return; }; jq -s "map(select($2)) | length" "$1"; }

DEC="$SD/../goalforge-decision.sh"
DONE="$SD/../goalforge-done-report.sh"
REPO="$(cd "$SD/../../../.." && pwd)"
SCHEMA="packages/goalforge/references/schema/stage-report.schema.json"

FD="$(stage 'done')"
"$DEC" record --feature-dir "$FD" --wp wp-01 --kind choice --what "use jq for parsing" --why "already a dependency" --reversible yes
"$DEC" record --feature-dir "$FD" --wp wp-02 --kind assumption --what "trace is append-only" --why "emitter contract" --reversible no
"$DEC" record --feature-dir "$FD" --kind scope --what "no done stage enum" --why "schema stays fixed" --reversible yes

"$DONE" "$FD"
RC=$?
OUT="$FD/done-report.md"
check "exit 0" test "$RC" -eq 0
check "done-report.md written" test -f "$OUT"
section() { awk -v h="## $2" '$0 == h {f=1; next} /^## / {f=0} f' "$1"; }
DA="$(section "$OUT" "Decided alone")"
check "Decided alone has exactly three entries" test "$(grep -c '^- ' <<<"$DA")" -eq 3
for e in "use jq for parsing.*why: already a dependency.*reversible: yes" \
         "trace is append-only.*why: emitter contract.*reversible: no" \
         "no done stage enum.*wp: feature.*why: schema stays fixed.*reversible: yes"; do
    check "entry matches /$e/" grep -qE "$e" <<<"$DA"
done
EV="$(section "$OUT" "Evidence for done")"
# Independent oracle: every gate.result row in the trace is cited by seq, gate and result.
while IFS=$'\t' read -r seq wp gate result; do
    check "evidence cites $wp seq $seq gate $gate $result" \
        grep -q -- "- seq $seq: gate $gate $result" <(awk -v h="### $wp" '$0 == h {f=1; next} /^#/ {f=0} f' <<<"$EV")
done < <(jq -r 'select(.type == "gate.result") | [.seq, .wp, .gate, .result] | @tsv' "$FD/trace-events.jsonl")

check "stage-report schema unchanged" git -C "$REPO" diff --quiet -- "$SCHEMA"
check "stage-report schema unchanged against HEAD" git -C "$REPO" diff --quiet HEAD -- "$SCHEMA"

# what/why with newlines and runs of blanks render on one line.
FD2="$(stage decision)"
"$DEC" record --feature-dir "$FD2" --kind choice --what $'split\n  across   lines' --why $'tab\tand\nnewline' --reversible no
"$DONE" "$FD2"
check "whitespace collapsed in what and why" grep -qF -- "- split across lines (wp: feature, kind: choice); why: tab and newline; reversible: no" "$FD2/done-report.md"
check "stage-report schema exists" test -f "$REPO/$SCHEMA"

echo "passed=$PASS failed=$FAIL"
[[ "$FAIL" -eq 0 ]]
