#!/usr/bin/env bash
# ci-lints.sh — repo lint dispatcher (CI gate and local pre-flight).
#
# Cross-WP contract — consumed by later work packages that register their own
# sections here; do not change these semantics without updating them:
#
#   --only <section>   repeatable; runs the AND-set of the named sections
#   (no arguments)     runs every registered section
#   unknown section    exit 2, with the valid section list on stderr
#   per section        prints `section <name>: PASS|FAIL (<n> items scanned)`
#   any section fails  exit 1
#   zero sections run  exit 2 — fail-closed, never a silent no-op
#   section scans 0    exit 2 — fail-closed, unless the section opted in via
#                      ALLOW_EMPTY_SECTIONS (empty by design)
#
# Registering a section: add its name to SECTIONS and define `lint_<name>`
# with dashes replaced by underscores. The function prints its violations to
# stderr, sets SCANNED to the number of items it examined (files, or refs for a
# section whose unit is a reference), and returns 0/1.
#
# Usage:
#   ci-lints.sh [--only <section>]...
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

# Registry of runnable sections, in run order.
SECTIONS=(author-paths manifest package-refs version privacy-marker retired-vocab prose-eval-ratchet relation-claims interview-contract pipe-search shellcheck)

# Opt-out list for the per-section zero-scan gate: sections named here may
# legitimately scan zero files and still report PASS. EMPTY BY DESIGN — a lint
# that silently stops matching any file is the failure mode this gate exists to
# catch, so a new section must opt in here deliberately, with a reason.
ALLOW_EMPTY_SECTIONS=()

# Set by each section function; read by the dispatcher for the report line.
SCANNED=0

usage() {
  printf 'usage: ci-lints.sh [--only <section>]...\nsections: %s\n' "${SECTIONS[*]}"
}

die() {
  local code="$1"; shift
  printf 'ci-lints: %s\n' "$*" >&2
  printf 'valid sections: %s\n' "${SECTIONS[*]}" >&2
  exit "$code"
}

# in_list <needle> <item>... — membership test. No pipeline, so no SIGPIPE.
in_list() {
  local needle="$1" item
  shift
  for item in "$@"; do
    [ "$item" = "$needle" ] && return 0
  done
  return 1
}

is_section() { in_list "$1" "${SECTIONS[@]}"; }

# Repo-relative file list for the given paths (tracked files only in a repo).
list_files() {
  if git rev-parse --git-dir >/dev/null 2>&1; then
    git ls-files -z -- "$@"
  else
    find "$@" -type f -print0 2>/dev/null
  fi
}

# ---------------------------------------------------------------------------
# Carve-outs — pre-declared, exact path + literal line substring.
# Never a blanket regex weakening: an entry suppresses one known occurrence.
# ---------------------------------------------------------------------------
CARVEOUT_FILE="scripts/lint-baselines/author-paths-carveouts.txt"
CARVEOUTS=()

load_carveouts() {
  CARVEOUTS=()
  [ -f "$CARVEOUT_FILE" ] || return 0
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"                        # CRLF-authored file
    line="${line%"${line##*[![:space:]]}"}"     # trailing whitespace
    case "$line" in ''|'#'*) continue ;; esac
    CARVEOUTS+=("$line")
  done < "$CARVEOUT_FILE"
}

carved_out() {
  local file="$1" content="$2" entry cpath cpat
  for entry in ${CARVEOUTS+"${CARVEOUTS[@]}"}; do
    cpath="${entry%%::*}"
    cpat="${entry#*::}"
    [ "$file" = "$cpath" ] || continue
    case "$content" in *"$cpat"*) return 0 ;; esac
  done
  return 1
}

# ---------------------------------------------------------------------------
# Section: author-paths
# ---------------------------------------------------------------------------

# Author-machine install paths in every real form, plus the dotfiles prefix and
# $COGWRIGHT_ROOT — the maintainer's checkout anchor, which resolves to nothing
# on an installed plugin and so must never be an anchor in shipped text.
AUTHOR_PATH_RE='(~|\$HOME|\$\{HOME\})/\.claude/skills/goalforge|\.\./skills/goalforge|\$HOME/dotfiles|\$\{?COGWRIGHT_ROOT\}?'
# The upstream slug hardcoded into shipped plugin text (installer copy is fine).
UPSTREAM_SLUG_RE='Truncuso/cogwright'

VIOLATIONS=0

# scan_pattern_set <regex> <file>... — report every non-carved-out match.
scan_pattern_set() {
  local re="$1"; shift
  [ "$#" -gt 0 ] || return 0
  # -Z terminates the file name with a NUL instead of ':', so a colon inside a
  # path can never be mistaken for the field separator: read the name up to the
  # NUL, then the `<lineno>:<content>` remainder up to the newline.
  local file rest lineno content
  while IFS= read -r -d '' file && IFS= read -r rest; do
    lineno="${rest%%:*}"; content="${rest#*:}"
    carved_out "$file" "$content" && continue
    printf '  %s:%s: %s\n' "$file" "$lineno" "$content" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done < <(grep -IHEnZ -- "$re" "$@" 2>/dev/null)
}

lint_author_paths() {
  load_carveouts
  VIOLATIONS=0

  local -a wide=() plugin_only=()
  local f
  while IFS= read -r -d '' f; do wide+=("$f"); done < <(list_files plugins scripts/install.sh)
  while IFS= read -r -d '' f; do plugin_only+=("$f"); done < <(list_files plugins)

  SCANNED=${#wide[@]}

  scan_pattern_set "$AUTHOR_PATH_RE" ${wide+"${wide[@]}"}
  scan_pattern_set "$UPSTREAM_SLUG_RE" ${plugin_only+"${plugin_only[@]}"}

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Section: manifest
#
# The generator-emitted reference manifest is the single authority for "which
# path does a shipped .md name" — this section never re-derives the token
# grammar, it only checks that every ref the manifest carries exists in the
# plugin tree. The wp-07 doctor reads the same file at install time.
#
# AUTHORITY IS CONDITIONAL: this section trusts the manifest to describe the
# CURRENT tree, which only holds while `scripts/goalforge-generate.sh --check`
# runs in the same CI job (the spec mandates the pairing). Without that drift
# gate a stale manifest passes here while the shipped .md files say something
# else entirely.
# ---------------------------------------------------------------------------
# GF_MANIFEST_FILE / GF_MANIFEST_ROOT: test seams, so a negative-case check can
# point the section at a scratch manifest instead of mutating the real one.
MANIFEST_FILE="${GF_MANIFEST_FILE:-plugins/goalforge/references/reference-manifest.json}"
MANIFEST_ROOT="${GF_MANIFEST_ROOT:-plugins/goalforge}"
# Sorted `<from>::<path>` set of KNOWN-dangling refs whose fix is owned by a
# named later WP. Removal-only: an entry whose ref resolves again fails just as
# loudly as a new dangling ref, so a stale entry is never quietly carried — and
# swapping an entry for a fresh violation is a visible edit to this file, which
# review is the contract that governs (no git-history check enforces it).
MANIFEST_BASELINE="scripts/lint-baselines/reference-manifest.baseline"
# Floor from the wp-02 goal block: a manifest that suddenly carries a handful of
# refs proves nothing about the tree, so an under-populated manifest is a
# failure in its own right. No ALLOW_EMPTY opt-in for this section.
MANIFEST_FLOOR=80

# Dangling `<from>::<path>` refs found by the section currently running.
DANGLING=()

# Deliberate exceptions to the ref grammar, shared by both ref sections.
REF_IGNORE_FILE="scripts/lint-baselines/reference-ignore.txt"

# check_ratchet <baseline-file> — compare DANGLING against a removal-only
# baseline. An unbaselined dangling ref is a violation, and so is an entry whose
# ref resolves again: the pair keeps the baseline honest — it can only shrink on
# its own, and every widening edit shows up in the diff for review.
check_ratchet() {
  local bf="$1" line ref
  local -a baseline=()
  if [ -f "$bf" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      case "$line" in ''|'#'*) continue ;; esac
      baseline+=("$line")
    done < "$bf"
  fi

  for ref in ${DANGLING+"${DANGLING[@]}"}; do
    in_list "$ref" ${baseline+"${baseline[@]}"} && continue
    printf '  dangling ref: %s -> %s\n' "${ref%%::*}" "${ref#*::}" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done

  for ref in ${baseline+"${baseline[@]}"}; do
    in_list "$ref" ${DANGLING+"${DANGLING[@]}"} && continue
    printf '  dead entry in %s (ref resolves now, delete it): %s\n' "$bf" "$ref" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done
}

# check_dead_ignores <root> [extractor-flag...] — the ignore list gets the same
# dead-entry leg as the baselines: an entry that suppresses NOTHING in the scan
# names an address that no longer occurs, and is a violation. The plugin-side
# call passes no --skip-top, so an entry firing only inside a PRESERVE'd file
# still counts as live (the manifest emitter skips those files; counting them
# here trades a weaker check for zero false failures).
check_dead_ignores() {
  local root="$1"; shift
  local out line
  if ! out=$(PYTHONDONTWRITEBYTECODE=1 python3 scripts/goalforge_refs.py ignores \
               --root "$root" --ignore "$REF_IGNORE_FILE" "$@" 2>&1); then
    printf '  %s: ignore-list scan failed\n%s\n' "$REF_IGNORE_FILE" "$out" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
    return 0
  fi
  [ -n "$out" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '  dead entry in %s (suppresses nothing, delete it): %s\n' \
      "$REF_IGNORE_FILE" "$line" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done <<<"$out"
}

lint_manifest() {
  VIOLATIONS=0
  DANGLING=()

  if [ ! -s "$MANIFEST_FILE" ]; then
    printf '  %s: missing or empty — run scripts/goalforge-generate.sh\n' \
      "$MANIFEST_FILE" >&2
    SCANNED=0
    return 1
  fi

  # `<from>::<path>` per ref, in manifest (sorted) order. The extractor's exit
  # status is captured for real: an unreadable or schema-wrong manifest must
  # fail the section, never leave it reporting on an empty ref list.
  local out
  if ! out=$(python3 -c 'import json,sys
m=json.load(open(sys.argv[1]))
assert m["schema"]==1, "unsupported manifest schema: %r" % (m.get("schema"),)
for r in m["refs"]:
    print("%s::%s" % (r["from"], r["path"]))' "$MANIFEST_FILE" 2>&1); then
    printf '  %s: unreadable\n%s\n' "$MANIFEST_FILE" "$out" >&2
    SCANNED=0
    return 1
  fi

  local -a refs=()
  local line
  if [ -n "$out" ]; then
    while IFS= read -r line; do refs+=("$line"); done <<<"$out"
  fi

  SCANNED=${#refs[@]}

  if [ "$SCANNED" -lt "$MANIFEST_FLOOR" ]; then
    printf '  %s: %d refs, below the floor of %d — the extractor stopped matching\n' \
      "$MANIFEST_FILE" "$SCANNED" "$MANIFEST_FLOOR" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  # Consumer-side validation: the manifest is data this section did not
  # produce, so a `path` is checked for shape before it is dereferenced. It must
  # be plugin-root-RELATIVE and stay inside the root (no absolute path, no `..`
  # segment), and it must name a FILE — a directory target is a ref the grammar
  # was supposed to exclude, not a resolving ref.
  local ref path
  for ref in ${refs+"${refs[@]}"}; do
    path="${ref#*::}"
    case "$path" in
      /*|..|../*|*/..|*/../*)
        printf '  %s: path escapes the plugin root: %s -> %s\n' \
          "$MANIFEST_FILE" "${ref%%::*}" "$path" >&2
        VIOLATIONS=$(( VIOLATIONS + 1 ))
        continue ;;
    esac
    [ -f "$MANIFEST_ROOT/$path" ] || DANGLING+=("$ref")
  done

  check_ratchet "$MANIFEST_BASELINE"
  check_dead_ignores "$MANIFEST_ROOT"

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Section: package-refs
#
# CI-only counterpart to `manifest`: the same token grammar
# (scripts/goalforge_refs.py — one definition, two anchors) over the AUTHORED
# package tree, which has no plugin-root name and therefore never ships a
# manifest of its own. Catches a dangling ref at the source file, before the
# generator carries it into the artifact.
# ---------------------------------------------------------------------------
PACKAGE_REFS_BASELINE="scripts/lint-baselines/package-refs-baseline.txt"
# Floor, same rationale as MANIFEST_FLOOR: a scan that suddenly finds a handful
# of refs proves nothing about the package tree (66 measured today).
PACKAGE_REFS_FLOOR=55

lint_package_refs() {
  VIOLATIONS=0
  DANGLING=()

  # GF_PACKAGE_ROOT: scan root, so a negative-case check can point the section
  # at a scratch copy instead of mutating the real tree.
  local root="${GF_PACKAGE_ROOT:-packages/goalforge}"
  if [ ! -d "$root" ]; then
    printf '  %s: not a directory\n' "$root" >&2
    SCANNED=0
    return 1
  fi

  # --skip-top evals: the generator excludes evals/ from the artifact, so a ref
  # authored there is never shipped and never belongs in this scan.
  # The extractor's exit status is captured for real — a failed extraction fails
  # the section instead of silently scanning nothing.
  local out
  if ! out=$(PYTHONDONTWRITEBYTECODE=1 python3 scripts/goalforge_refs.py scan \
               --root "$root" --ignore "$REF_IGNORE_FILE" --package \
               --skip-top evals 2>&1); then
    printf '  %s: reference extractor failed\n%s\n' "$root" "$out" >&2
    SCANNED=0
    return 1
  fi

  local -a scan=()
  local line
  if [ -n "$out" ]; then
    while IFS= read -r line; do scan+=("$line"); done <<<"$out"
  fi

  SCANNED=${#scan[@]}

  if [ "$SCANNED" -lt "$PACKAGE_REFS_FLOOR" ]; then
    printf '  %s: %d refs, below the floor of %d — the extractor stopped matching\n' \
      "$root" "$SCANNED" "$PACKAGE_REFS_FLOOR" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  # `<0|1>\t<from>::<path>`, 1 = the path exists in the scanned tree.
  for line in ${scan+"${scan[@]}"}; do
    case "$line" in 0*) DANGLING+=("${line#*$'\t'}") ;; esac
  done

  check_ratchet "$PACKAGE_REFS_BASELINE"
  check_dead_ignores "$root" --package --skip-top evals

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# version — every README catalog row agrees with the SKILL.md it quotes.
#
# PACKAGE ROW. packages/goalforge/SKILL.md `metadata.version` is the only
# hand-bumped value; plugins/goalforge/.claude-plugin/plugin.json `version` is
# generated from it and the README `**goalforge**` row quotes it. That row is a
# three-way check.
#
# SUB-CAPABILITY ROWS. Every README row of the shape `| **<name>** (vX.Y.Z) |`
# is checked two-way against `packages/goalforge/<name>/SKILL.md`
# `metadata.version`, for each `<name>` that has such a file. Same authority
# rule, applied per child: a child version bump that forgets the README, or a
# README quote for a version the child never had, fails here.
#
# Semantics are pinned FAIL-CLOSED, because an equality-only comparison passes
# when both sides are empty:
#   - every SKILL.md value MUST match ^[0-9]+\.[0-9]+\.[0-9]+$
#   - an absent or empty value on ANY side of ANY row is a FAIL
#   - a missing plugin.json `version` key is a FAIL (distinct from an empty one)
#
# The scan unit is the CATALOG ROW: SCANNED is 1 (the goalforge row, whatever
# its three sides do) plus the number of sub-capability rows checked. A row that
# stops matching therefore shows up as a falling SCANNED, and the floor below
# turns that into a FAIL rather than a silent PASS — bump it deliberately in the
# change that adds or removes a shipped sub-capability, alongside the skill
# count quoted in the goalforge catalog row.
# ---------------------------------------------------------------------------
VERSION_SUBCAP_MIN_ROWS=2

# skill_md_version <SKILL.md> — print the frontmatter `metadata.version` scalar.
skill_md_version() {
  awk '/^---$/{f++;next} f==1 && /^  version:/{gsub(/[" ]/,"",$2);print $2;exit}' "$1"
}

lint_version() {
  VIOLATIONS=0

  # GF_SKILL_MD / GF_PLUGIN_JSON / GF_README: per-side overrides, so a negative
  # case can point one side at a scratch copy instead of mutating the real tree.
  local skill_md="${GF_SKILL_MD:-packages/goalforge/SKILL.md}"
  local plugin_json="${GF_PLUGIN_JSON:-plugins/goalforge/.claude-plugin/plugin.json}"
  local readme="${GF_README:-README.md}"
  local pkg_dir="${GF_PACKAGE_DIR:-packages/goalforge}"

  SCANNED=1

  # ── SKILL.md metadata.version — the authority ──
  local sv=""
  if [ ! -f "$skill_md" ]; then
    printf '  %s: not a file\n' "$skill_md" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  else
    sv="$(skill_md_version "$skill_md")"
    if ! grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<<"$sv"; then
      printf '  %s: metadata.version is absent, empty, or not semver: %s\n' \
        "$skill_md" "'$sv'" >&2
      VIOLATIONS=$(( VIOLATIONS + 1 ))
      sv=""
    fi
  fi

  # ── plugin.json version — generated ──
  local pv="" rc=0
  pv="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(3) if "version" not in d else print(d["version"] if isinstance(d["version"], str) else "")' \
        "$plugin_json" 2>/dev/null)"
  rc=$?
  if [ "$rc" -eq 3 ]; then
    printf '  %s: no "version" key\n' "$plugin_json" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
    pv=""
  elif [ "$rc" -ne 0 ]; then
    printf '  %s: unreadable or not JSON\n' "$plugin_json" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
    pv=""
  elif [ -z "$pv" ]; then
    printf '  %s: "version" is empty\n' "$plugin_json" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  # ── README catalog quote — the goalforge row's (vX.Y.Z) ──
  local rv=""
  if [ ! -f "$readme" ]; then
    printf '  %s: not a file\n' "$readme" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  else
    rv="$(sed -n 's/^| \*\*goalforge\*\* |[^|]*(v\([^)]*\)).*/\1/p' "$readme" | head -n1)"
    if [ -z "$rv" ]; then
      printf '  %s: no goalforge catalog row carrying a (vX.Y.Z) quote\n' "$readme" >&2
      VIOLATIONS=$(( VIOLATIONS + 1 ))
    fi
  fi

  # ── Agreement — only meaningful once every side produced a value ──
  if [ -n "$sv" ] && [ -n "$pv" ] && [ "$pv" != "$sv" ]; then
    printf '  %s: version %s != %s metadata.version %s\n' \
      "$plugin_json" "$pv" "$skill_md" "$sv" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi
  if [ -n "$sv" ] && [ -n "$rv" ] && [ "$rv" != "$sv" ]; then
    printf '  %s: goalforge catalog quotes v%s != %s metadata.version %s\n' \
      "$readme" "$rv" "$skill_md" "$sv" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  # ── Sub-capability catalog rows — one two-way check per row ──
  local rows=0 name quoted child_md cv
  if [ -f "$readme" ]; then
    while IFS='|' read -r name quoted; do
      [ -n "$name" ] || continue
      child_md="$pkg_dir/$name/SKILL.md"
      # A row naming something this package does not ship as a child skill is
      # out of scope here (it is the package catalog's own business), so it is
      # not counted as a checked row either.
      [ -f "$child_md" ] || continue
      rows=$(( rows + 1 ))

      cv="$(skill_md_version "$child_md")"
      if ! grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<<"$cv"; then
        printf '  %s: metadata.version is absent, empty, or not semver: %s\n' \
          "$child_md" "'$cv'" >&2
        VIOLATIONS=$(( VIOLATIONS + 1 ))
        continue
      fi
      if [ -z "$quoted" ]; then
        printf '  %s: %s catalog row carries an empty version quote\n' \
          "$readme" "$name" >&2
        VIOLATIONS=$(( VIOLATIONS + 1 ))
        continue
      fi
      if [ "$quoted" != "$cv" ]; then
        printf '  %s: %s catalog quotes v%s != %s metadata.version %s\n' \
          "$readme" "$name" "$quoted" "$child_md" "$cv" >&2
        VIOLATIONS=$(( VIOLATIONS + 1 ))
      fi
    done < <(sed -n 's/^| \*\*\([A-Za-z0-9_-]*\)\*\* (v\([^)]*\)).*/\1|\2/p' "$readme")
  fi

  if [ "$rows" -lt "$VERSION_SUBCAP_MIN_ROWS" ]; then
    printf '  %s: %d sub-capability catalog rows matched, below the floor of %d — rows stopped matching, or one was dropped; rebaseline deliberately\n' \
      "$readme" "$rows" "$VERSION_SUBCAP_MIN_ROWS" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi
  SCANNED=$(( SCANNED + rows ))

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# privacy-marker — the child skills route back to the parent front door.
#
# The generator (rewrite class ix) prefixes every generated CHILD skill
# description with a fixed marker; the parent description is untouched. This
# section proves that on the SHIPPED artifact, over PARSED frontmatter rather
# than grep, because the assertion is about the description VALUE a plugin
# loader sees — a raw text match would pass on a marker that landed outside the
# scalar, or inside a comment.
#
# python3 + PyYAML is a declared HARD dependency here (as it is for the wp-07
# doctor dep check): an unparseable frontmatter must FAIL, and only a real YAML
# parse can tell that apart from a marker that is merely absent.
#
# Scan unit is the child SKILL.md, so SCANNED is the child count. The child
# NAME SET is PINNED: a child silently dropped or renamed by the generator, or
# added at source without review, is exactly what this section exists to catch.
# The set is compared with plugins/goalforge/skills/*/ and with the package
# child dirs packages/goalforge/*/SKILL.md, so adding a child needs both edits
# by design — together with the skill count quoted in the goalforge catalog
# row. Every one of these children is plugin-discoverable, so the package
# Gotcha must carry PRIVACY_GOTCHA_PHRASE.
#
# The marker literal itself lives INSIDE the python heredoc, not in a shell
# variable passed through argv — see the note there.
# ---------------------------------------------------------------------------

# Cap on the parsed description length. THE UNIT IS CHARACTERS, by decision:
# it is what a YAML-level reader counts, and it is stable under the em dash the
# marker carries. The unit the plugin LOADER enforces is unpinned upstream, so
# this is our unit, not a mirror of theirs. Worst case in the tree today is
# archive at 1023 characters — 1 character of headroom — which is 1031 BYTES in
# UTF-8: if the loader turns out to cap bytes, that child is already over
# today. Tracked residual (wp-09 / feature-2). Note the marker alone consumes
# 61 characters of every child's budget.
PRIVACY_MAX_DESC=1024
PRIVACY_EXPECTED_CHILDREN="archive capture decompose execute harden onboard plan-index prototype redecompose run spec verify wayfind"
PRIVACY_GOTCHA_PHRASE="plugin-discoverable as goalforge:<child>"

lint_privacy_marker() {
  VIOLATIONS=0

  if ! python3 -c 'import yaml' 2>/dev/null; then
    die 2 "privacy-marker requires python3 + PyYAML (declared hard dependency)"
  fi

  local n rc=0
  n="$(python3 - "$PRIVACY_MAX_DESC" "$PRIVACY_EXPECTED_CHILDREN" "$PRIVACY_GOTCHA_PHRASE" <<'PY'
import glob, sys, yaml

# MARKER is a PYTHON LITERAL, mirroring MARKER in scripts/goalforge-generate.sh
# — deliberately NOT passed through argv. It carries an em dash, and argv is
# decoded with the process locale: under an ASCII locale (LC_ALL=C with UTF-8
# mode off) the em dash arrives surrogate-escaped and every child false-FAILs
# against a description read as UTF-8. Python SOURCE is always decoded as UTF-8
# (PEP 3120), so the literal is locale-proof.
MARKER = "goalforge-internal — use entry commands; do not auto-trigger"
# The distinctive TAIL, asserted on the parent. The marker's head words recur
# in ordinary prose; this phrase does not.
TAIL = "do not auto-trigger"

max_desc, expected, phrase = int(sys.argv[1]), set(sys.argv[2].split()), sys.argv[3]
parent = "plugins/goalforge/SKILL.md"
package_parent = "packages/goalforge/SKILL.md"
children = sorted(glob.glob("plugins/goalforge/skills/*/SKILL.md"))
bad = 0


def description(path):
    """Parsed top-level `description`, or None with the reason printed."""
    try:
        raw = open(path, encoding="utf-8").read()
    except OSError as exc:
        print("  %s: unreadable (%s)" % (path, exc), file=sys.stderr)
        return None
    # Line-based delimiter scan, mirroring inject_marker in the generator: a
    # substring split on "---" would cut a description that itself contains a
    # triple hyphen and false-FAIL on unparseable frontmatter.
    lines = raw.split("\n")
    if not lines or lines[0].strip() != "---":
        print("  %s: no leading YAML frontmatter block" % path, file=sys.stderr)
        return None
    end = next((i for i in range(1, len(lines)) if lines[i].strip() == "---"), None)
    if end is None:
        print("  %s: unterminated YAML frontmatter block" % path, file=sys.stderr)
        return None
    try:
        fm = yaml.safe_load("\n".join(lines[1:end]))
    except yaml.YAMLError as exc:
        print("  %s: frontmatter does not parse as YAML (%s)"
              % (path, str(exc).replace("\n", " ")), file=sys.stderr)
        return None
    if not isinstance(fm, dict) or not isinstance(fm.get("description"), str):
        print("  %s: no string `description` in frontmatter" % path, file=sys.stderr)
        return None
    return fm["description"]


print(len(children))  # SCANNED, on stdout; violations go to stderr

trees = {
    "plugins/goalforge/skills/": {p.split("/")[-2] for p in children},
    "packages/goalforge/": {p.split("/")[-2]
                            for p in glob.glob("packages/goalforge/*/SKILL.md")},
}
for where, found in trees.items():
    if found != expected:
        print("  %s: child set differs from the pinned name set; unexpected: %s;"
              " missing: %s" % (where, " ".join(sorted(found - expected)) or "-",
                                " ".join(sorted(expected - found)) or "-"),
              file=sys.stderr)
        bad += 1

try:
    gotcha = open(package_parent, encoding="utf-8").read()
except OSError as exc:
    gotcha = ""
    print("  %s: unreadable (%s)" % (package_parent, exc), file=sys.stderr)
if phrase not in gotcha:
    print("  %s: Gotcha lacks the pinned phrase %r" % (package_parent, phrase),
          file=sys.stderr)
    bad += 1

for path in children:
    desc = description(path)
    if desc is None:
        bad += 1
        continue
    if not desc.startswith(MARKER):
        print("  %s: description does not start with the privacy marker" % path,
              file=sys.stderr)
        bad += 1
    # Prefix INTEGRITY, not mere presence: exactly one marker (a re-run of the
    # generator over already-generated output would stack a second one), and
    # the original trigger wording still there behind it.
    elif desc.count(MARKER) != 1:
        print("  %s: description carries the privacy marker %d times, expected 1"
              % (path, desc.count(MARKER)), file=sys.stderr)
        bad += 1
    elif len(desc) <= len(MARKER) + 1:
        print("  %s: description is the bare privacy marker — the original "
              "wording did not survive injection" % path, file=sys.stderr)
        bad += 1
    if len(desc) > max_desc:
        print("  %s: description is %d chars, over the %d cap"
              % (path, len(desc), max_desc), file=sys.stderr)
        bad += 1

parent_desc = description(parent)
if parent_desc is None:
    bad += 1
elif TAIL in parent_desc:
    print("  %s: parent description carries the child marker (%r)"
          % (parent, TAIL), file=sys.stderr)
    bad += 1

sys.exit(1 if bad else 0)
PY
  )" || rc=$?

  SCANNED="${n:-0}"
  VIOLATIONS="$rc"

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# retired-vocab — no NEW retired `sdd-*` chain vocabulary enters goalforge prose.
#
# ZERO-NEW RATCHET, not a cleanup gate. A repo-wide `sdd-*` ban is unsatisfiable
# and always will be: `.sdd-transitions.jsonl` is the persisted transition
# ledger's filename (renaming it orphans every plans/ feature directory that
# already carries one), and it is permanent by decision. So every occurrence
# living on the tree at registration is carved out in RETIRED_VOCAB_CARVEOUT_FILE
# with the work item that retires it, and the only thing this section can catch
# is a NEW one.
#
# Pattern is the case-sensitive literal `sdd-`, deliberately not `sdd[-_]` and
# not case-insensitive: `SDD_PLANS_DIR` is a deliberate retention (spec
# §Non-Goal), and the underscore keeps it out of the match set without needing a
# carve-out entry that would then be a dead entry.
#
# Scan unit is the .md file, so SCANNED is the file count. No ALLOW_EMPTY opt-in.
# ---------------------------------------------------------------------------
RETIRED_VOCAB_CARVEOUT_FILE="scripts/lint-baselines/retired-vocab-carveouts.txt"
RETIRED_VOCAB_TOKEN='sdd-'
# Tracked-file pathspecs defining the prose in scope: authored tree + its
# generated mirror.
RETIRED_VOCAB_PATHS=('packages/goalforge/*.md' 'plugins/goalforge/*.md')

# Parallel arrays: entry text, and whether it suppressed anything this run.
RV_ENTRIES=()
RV_USED=()

load_retired_vocab_carveouts() {
  RV_ENTRIES=()
  RV_USED=()
  [ -f "$RETIRED_VOCAB_CARVEOUT_FILE" ] || return 0
  local line raw_pat
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"                        # CRLF-authored file
    case "$line" in '#'*) continue ;; esac
    # MALFORMED guard, checked BEFORE the trim below. The wholesale (whole-file)
    # shape is the DOCUMENTED, explicit `path::` — nothing after the separator.
    # `path::<spaces>` is a different thing: an author who meant a substring and
    # typed whitespace. The trailing-whitespace trim would silently widen it to
    # wholesale, so refuse the file instead of guessing.
    if [ "${line#*::}" != "$line" ]; then
      raw_pat="${line#*::}"
      if [ -n "$raw_pat" ] && [ -z "${raw_pat%"${raw_pat##*[![:space:]]}"}" ]; then
        die 2 "malformed carve-out in $RETIRED_VOCAB_CARVEOUT_FILE (whitespace-only substring after '::'; use a bare 'path::' for the wholesale shape): $line"
      fi
    fi
    line="${line%"${line##*[![:space:]]}"}"     # trailing whitespace
    case "$line" in '') continue ;; esac
    RV_ENTRIES+=("$line")
    RV_USED+=(0)
  done < "$RETIRED_VOCAB_CARVEOUT_FILE"
}

# rv_carved_out <file> <line-content> — true if an entry covers this occurrence,
# marking that entry live. An entry with an EMPTY substring is the wholesale
# shape: it covers the whole file (used only for the two alias-map copies).
rv_carved_out() {
  local file="$1" content="$2" i entry cpath cpat
  for i in ${RV_ENTRIES+"${!RV_ENTRIES[@]}"}; do
    entry="${RV_ENTRIES[$i]}"
    cpath="${entry%%::*}"
    cpat="${entry#*::}"
    [ "$file" = "$cpath" ] || continue
    if [ -z "$cpat" ]; then
      RV_USED[$i]=1
      return 0
    fi
    case "$content" in
      *"$cpat"*) RV_USED[$i]=1; return 0 ;;
    esac
  done
  return 1
}

lint_retired_vocab() {
  VIOLATIONS=0
  load_retired_vocab_carveouts

  local -a files=()
  local f
  while IFS= read -r -d '' f; do files+=("$f"); done \
    < <(list_files "${RETIRED_VOCAB_PATHS[@]}")

  SCANNED=${#files[@]}
  # Zero scanned files is the dispatcher's fail-closed case; return here so the
  # grep below is never handed an empty argument list (which would read stdin).
  [ "$SCANNED" -gt 0 ] || return 1

  local rest lineno content
  while IFS= read -r -d '' f && IFS= read -r rest; do
    lineno="${rest%%:*}"; content="${rest#*:}"
    rv_carved_out "$f" "$content" && continue
    printf '  %s:%s: retired vocabulary `%s`: %s\n' \
      "$f" "$lineno" "$RETIRED_VOCAB_TOKEN" "$content" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done < <(grep -IHnZ -F -e "$RETIRED_VOCAB_TOKEN" -- "${files[@]}" 2>/dev/null)

  # Dead-entry leg, same contract as the sibling baselines: an entry that
  # suppresses nothing names an occurrence that no longer exists, so delete it.
  local i
  for i in ${RV_ENTRIES+"${!RV_ENTRIES[@]}"}; do
    [ "${RV_USED[$i]}" -eq 1 ] && continue
    printf '  dead entry in %s (suppresses nothing, delete it): %s\n' \
      "$RETIRED_VOCAB_CARVEOUT_FILE" "${RV_ENTRIES[$i]}" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# prose-eval-ratchet — the prose-eval assertion count may fall, never rise.
#
# COUNTING RULE, PINNED. An assertion is a line starting `check ` at column 0 in
# a tracked file under any `*/evals/` path. `check` is the harness wrapper (see
# packages/goalforge/execute/evals/run.sh), so the CALL SITE is the unit, not the
# `grep -qF` token inside it. Reproduce the frozen number with exactly:
#
#     git ls-files | grep '/evals/' | xargs grep -hoI '^check ' | wc -l
#
# CAP-ONLY, deliberately. Deletion is unguarded at the assertion level because
# prose-eval rework is a spec §Non-Goal owned by feature 2; what this section
# freezes is that the corpus does not GROW while that rework is pending.
#
# FLOOR. SCANNED is the number of eval files, with an explicit floor: the
# dispatcher's zero-scan gate only catches a literal 0, and this is a corpus
# feature 2 may delete wholesale, so a scan that suddenly finds a handful of
# files must fail rather than pass. Same rationale as MANIFEST_FLOOR and
# PACKAGE_REFS_FLOOR.
#
# Both constants are frozen against the tree measured at wp-09 task-02
# execution: 337 assertions across 181 files. Re-frozen at 341 on 2026-08-11:
# the human-adjudicated commit_exempt proposal (goalforge-verify 2.1.0) added
# 4 STATIC-CONTRACT checks to verify/evals/run.sh, each pinning a SKILL.md
# contract line that the deterministic goalforge-validate.test.sh cases lock
# behaviourally. Deliberate, reviewed growth — not creep.
#
# Re-frozen at 342 on 2026-08-13: commit 91aa914 added one STATIC-CONTRACT check
# to decompose/evals/run.sh pinning that the Add-WP section documents the
# `--derived-from` / `--source` flag pair. Add-WP is prose-enforced (there is no
# add-wp script), so the doc contract is the only assertable surface for that
# flag pair. Human-adjudicated 2026-08-13. Deliberate, reviewed growth — not
# creep.
# ---------------------------------------------------------------------------
PROSE_EVAL_CAP=342
PROSE_EVAL_FILE_FLOOR=150

lint_prose_eval_ratchet() {
  VIOLATIONS=0

  local -a files=()
  local f
  while IFS= read -r -d '' f; do
    case "$f" in */evals/*) files+=("$f") ;; esac
  done < <(list_files .)

  SCANNED=${#files[@]}
  [ "$SCANNED" -gt 0 ] || return 1

  if [ "$SCANNED" -lt "$PROSE_EVAL_FILE_FLOOR" ]; then
    printf '  %d eval files, below the floor of %d — the corpus shrank; rebaseline deliberately\n' \
      "$SCANNED" "$PROSE_EVAL_FILE_FLOOR" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  local count
  count=$(grep -hoI '^check ' -- "${files[@]}" 2>/dev/null | wc -l)
  count="${count//[[:space:]]/}"

  if [ "$count" -gt "$PROSE_EVAL_CAP" ]; then
    printf '  %d prose-eval assertions, above the frozen cap of %d — the ratchet is cap-only\n' \
      "$count" "$PROSE_EVAL_CAP" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# relation-claims — no public doc may assert the self-containment claim family
# that wp-09 falsified.
#
# goalforge declares a HARD `requires` edge on the interview plugin, and the
# wp-09 install spike observed that a missing dependency is an install FAILURE,
# not a graceful degrade. Four public surfaces asserted the opposite; the sweep
# that corrected them was driven by a hand-enumerated file list and missed
# INSTALL.md. This section replaces that list with a repo-wide RATCHET over the
# four known sentences, so the next relation-strength flip cannot leave a public
# doc carrying one of them behind.
#
# Scope limit, stated so it is not mistaken for more than it is: this bans four
# specific literals, NOT the claim class. A fresh paraphrase ("no plugin needs
# any other") passes. Add the literal here when one is found; a semantic ban
# would need a different instrument.
#
# Scan unit is the tracked `.md` file, so SCANNED is the file count. No
# ALLOW_EMPTY opt-in — the repo always carries public markdown.
#
# Matching is case-insensitive fixed-string: these are prose sentences that may
# start a sentence ("Installing goalforge alone always works"), and a
# case-sensitive miss is exactly the failure this section exists to catch.
# ---------------------------------------------------------------------------
RELATION_CLAIMS_BANNED=(
  'installing one never requires another'
  'packaged so each system installs standalone'
  'installing any single system alone always works'
  'alone always works'
)
# Path prefixes out of scope. `plans/` is gitignored by design (private planning
# tree) and `docs/analysis/` records historical audits that legitimately QUOTE
# the retired claims as evidence — banning them there would falsify the record.
RELATION_CLAIMS_EXCLUDE=('plans/' 'docs/analysis/')

lint_relation_claims() {
  VIOLATIONS=0

  local -a files=()
  local f e skip
  while IFS= read -r -d '' f; do
    case "$f" in *.md) ;; *) continue ;; esac
    skip=0
    for e in "${RELATION_CLAIMS_EXCLUDE[@]}"; do
      case "$f" in "$e"*) skip=1; break ;; esac
    done
    [ "$skip" -eq 0 ] && files+=("$f")
  done < <(list_files .)

  SCANNED=${#files[@]}
  # Zero scanned files is the dispatcher's fail-closed case; return here so the
  # grep below is never handed an empty argument list (which would read stdin).
  [ "$SCANNED" -gt 0 ] || return 1

  local -a pat_args=()
  local p
  for p in "${RELATION_CLAIMS_BANNED[@]}"; do pat_args+=(-e "$p"); done

  local rest lineno content
  while IFS= read -r -d '' f && IFS= read -r rest; do
    lineno="${rest%%:*}"; content="${rest#*:}"
    printf '  %s:%s: falsified self-containment claim (goalforge hard-requires interview): %s\n' \
      "$f" "$lineno" "$content" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  done < <(grep -IHnZ -i -F "${pat_args[@]}" -- "${files[@]}" 2>/dev/null)

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# interview-contract — the wp-13 audit-debt pins (F10a, F11).
#
# Three checks over FIVE repo-tracked surfaces. Every input is resolved from a
# repo-relative path, so the section behaves identically on the author machine
# and on a CI runner — `scripts/ci-lints.sh` is a GitHub Actions gate step
# (.github/workflows/validate-plugins.yml, step `repo lints`, ubuntu-latest with
# no Claude install and therefore no plugin cache). NO check here may read a path
# outside the repo. The claim that the INSTALLED interview plugin still matches
# the vendored enum fixture is NOT CI-enforceable and lives only in the
# machine-local `scripts/interview-contract-sync.sh`, which no workflow runs
# against a real install (its hermetic test, with a fake HOME, runs in CI).
#
#   C1 (F10a) — the vendored enum fixture declares EXACTLY the five frozen
#               `HANDOFF_SUGGESTION` members, asserted as a SET. The two
#               independent substring greps in packages/goalforge/evals/run.sh
#               survive both a sixth member and a dropped one; set equality does
#               not.                                                    (1 file)
#   C3 (F11)  — the interview row lives under `requires:` with its degrade line,
#               is ABSENT from `recommends:`, and the generated manifest agrees.
#               F11's premise ("no WP decides where the row lives post-flip") is
#               FALSIFIED — wp-09 decided it. This replaces the accidental
#               coverage of scripts/goalforge-generate.sh, which only FATALs on
#               an EMPTY `requires:` and therefore holds only while interview is
#               the sole entry.                                        (2 files)
#   C5        — ONE interview pin: relations.yaml's version is exact X.Y.Z; the
#               marketplace ref is v<pin> with a 40-hex sha (CI has no elicitforge
#               checkout, so the sha's tag match is NOT checked); the generated
#               manifest carries the pin; and the pin ledger's last row is the
#               current (goalforge version, pin) pair, so a pin change ships
#               under a new goalforge version.                         (4 files)
#
# RETIRED LEGS, not weakened ones. C2 (F10b) asserted over the §Per-stage
# routing table of references/fidelity.md and C4 (F12) over
# interview/SKILL.md's `specialization` disambiguation literal. wp-01
# (goalforge-overhaul) deleted both subjects outright — T8 cut the per-stage
# routing table from fidelity.md, T1 deleted the `goalforge-interview` child
# skill — so both legs now assert over text that no longer exists anywhere and
# can only ever be red. The `interview` PLUGIN dependency they sat beside is
# untouched and still gated, by C3.
#
# MISSING INPUT IS A VIOLATION, NEVER A SKIP. Every surface is repo-tracked, so
# "not present" always means something is wrong, never "not applicable". There is
# no WARN-skip branch and no `2>/dev/null` that resolves into a passing state:
# deleting any file this section reads makes it RED, not green. The one negative
# leg (interview must not appear under `recommends:`) is CONJOINED behind the two
# `requires:` positives, which fail first if relations.yaml is gutted.
#
# GF_IC_*: test seams, following the GF_MANIFEST_FILE / GF_MANIFEST_ROOT
# precedent above, so each check has an unattended mutation probe that points the
# section at a scratch copy instead of mutating a real file.
# ---------------------------------------------------------------------------
GF_IC_ENUM_FIXTURE="${GF_IC_ENUM_FIXTURE:-scripts/lint-baselines/interview-contract-enum.txt}"
GF_IC_RELATIONS="${GF_IC_RELATIONS:-packages/goalforge/relations.yaml}"
GF_IC_PLUGIN_JSON="${GF_IC_PLUGIN_JSON:-plugins/goalforge/.claude-plugin/plugin.json}"
GF_IC_MARKETPLACE="${GF_IC_MARKETPLACE:-.claude-plugin/marketplace.json}"
GF_IC_PIN_LEDGER="${GF_IC_PIN_LEDGER:-scripts/lint-baselines/goalforge-interview-pins.txt}"

# The frozen set, joined the way ic_enum_set() joins the fixture. Vendored from
# the interview plugin's references/signals-contract.md §Frozen
# HANDOFF_SUGGESTION enum (v1.1.0); see the fixture header for the pin contract.
IC_ENUM_EXPECTED='deferred expert:<role> high-fidelity research user-judgment'
IC_RELATIONS_ENTRY='- name: interview'
IC_RELATIONS_DEGRADE='degrade: one-question-at-a-time AskUserQuestion loop in the main session'
IC_MANIFEST_DEP='"dependencies": [{"name": "interview"'

# ic_enum_set <file> — drop `#` comments and blank lines, sort under LC_ALL=C,
# join with single spaces. Set equality covers a sixth member and a dropped
# member alike; two independent substring probes cover neither.
ic_enum_set() {
  local joined
  joined="$(grep -v '^[[:space:]]*#' "$1" | grep -v '^[[:space:]]*$' \
            | LC_ALL=C sort | tr '\n' ' ')"
  printf '%s' "${joined% }"
}

# ic_yaml_block <file> <top-level-key> — slice from `<key>:` to the next
# top-level key. Same shape as the awk in wp-13 task-03.
ic_yaml_block() {
  awk -v key="$2" '$0 == key ":" {f=1; next} f && /^[a-z][a-z-]*:$/ {f=0} f' "$1"
}

lint_interview_contract() {
  VIOLATIONS=0
  SCANNED=0
  local found req rec requires_ok

  # --- C1: the vendored enum fixture declares exactly the five members ------
  SCANNED=$(( SCANNED + 1 ))
  if [ ! -f "$GF_IC_ENUM_FIXTURE" ]; then
    printf '  %s: vendored enum fixture missing\n' "$GF_IC_ENUM_FIXTURE" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  else
    found="$(ic_enum_set "$GF_IC_ENUM_FIXTURE")"
    if [ "$found" != "$IC_ENUM_EXPECTED" ]; then
      printf '  %s: frozen HANDOFF_SUGGESTION enum drifted\n' "$GF_IC_ENUM_FIXTURE" >&2
      printf '    expected: %s\n    found:    %s\n' "$IC_ENUM_EXPECTED" "$found" >&2
      VIOLATIONS=$(( VIOLATIONS + 1 ))
    fi
  fi

  # --- C3: interview is a HARD requirement, and the manifest agrees ---------
  SCANNED=$(( SCANNED + 1 ))
  requires_ok=0
  if [ ! -f "$GF_IC_RELATIONS" ]; then
    printf '  %s: relations file missing\n' "$GF_IC_RELATIONS" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  else
    requires_ok=1
    req="$(ic_yaml_block "$GF_IC_RELATIONS" requires)"
    if ! grep -qF -e "$IC_RELATIONS_ENTRY" <<<"$req"; then
      printf '  %s: `requires:` block does not carry `%s`\n' \
        "$GF_IC_RELATIONS" "$IC_RELATIONS_ENTRY" >&2
      VIOLATIONS=$(( VIOLATIONS + 1 ))
      requires_ok=0
    fi
    if ! grep -qF -e "$IC_RELATIONS_DEGRADE" <<<"$req"; then
      printf '  %s: the interview `requires:` entry lost its degrade line\n' \
        "$GF_IC_RELATIONS" >&2
      VIOLATIONS=$(( VIOLATIONS + 1 ))
      requires_ok=0
    fi
    # Negative leg, conjoined behind both positives so a gutted file can never
    # be the thing that satisfies it.
    if [ "$requires_ok" -eq 1 ]; then
      rec="$(ic_yaml_block "$GF_IC_RELATIONS" recommends)"
      if grep -qF -e "$IC_RELATIONS_ENTRY" <<<"$rec"; then
        printf '  %s: interview appears under `recommends:` — it is a HARD requirement (wp-09)\n' \
          "$GF_IC_RELATIONS" >&2
        VIOLATIONS=$(( VIOLATIONS + 1 ))
      fi
    fi
  fi

  SCANNED=$(( SCANNED + 1 ))
  if [ ! -f "$GF_IC_PLUGIN_JSON" ]; then
    printf '  %s: generated plugin manifest missing\n' "$GF_IC_PLUGIN_JSON" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  elif ! grep -qF -e "$IC_MANIFEST_DEP" "$GF_IC_PLUGIN_JSON"; then
    printf '  %s: manifest does not carry %s\n' "$GF_IC_PLUGIN_JSON" "$IC_MANIFEST_DEP" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  # --- C5: ONE interview pin --------------------------------------------------
  # The installer matches relations.yaml's version against interview--v<ver>
  # tags and lets the matched tag override the marketplace ref/sha. A range
  # there floats to the newest matching tag on every update, past the
  # marketplace pin (2026-12-10: ^1.0.0 resolved as "highest tag"). So the
  # version is exact, and the marketplace ref and the generated manifest name
  # the same release; the ledger ties each pin to a goalforge release. Missing
  # input is a violation, like every check here.
  if ! python3 -c 'import yaml' 2>/dev/null; then
    die 2 "interview-contract requires python3 + PyYAML (declared hard dependency)"
  fi
  SCANNED=$(( SCANNED + 1 ))
  if ! found="$(GF_IC_RELATIONS="$GF_IC_RELATIONS" GF_IC_PLUGIN_JSON="$GF_IC_PLUGIN_JSON" \
                GF_IC_MARKETPLACE="$GF_IC_MARKETPLACE" GF_IC_PIN_LEDGER="$GF_IC_PIN_LEDGER" \
                python3 - <<'PYEOF' 2>&1
import json, os, re, sys
import yaml

try:
    rel = yaml.safe_load(open(os.environ["GF_IC_RELATIONS"])) or {}
    mkt = json.load(open(os.environ["GF_IC_MARKETPLACE"]))
    man = json.load(open(os.environ["GF_IC_PLUGIN_JSON"]))
    ledger = [l.split() for l in open(os.environ["GF_IC_PIN_LEDGER"])
              if l.strip() and not l.lstrip().startswith("#")]
except (OSError, ValueError, yaml.YAMLError) as e:
    sys.exit(f"cannot read pin inputs: {e}")
pins = [r.get("version") for r in rel.get("requires") or [] if r.get("name") == "interview"]
if len(pins) != 1 or not re.fullmatch(r"\d+\.\d+\.\d+", str(pins[0])):
    sys.exit(f"relations.yaml interview version must be one exact X.Y.Z, found {pins}")
pin = pins[0]
srcs = [p.get("source") for p in mkt.get("plugins", []) if p.get("name") == "interview"]
refs = [s.get("ref") for s in srcs if isinstance(s, dict)]
shas = [s.get("sha") for s in srcs if isinstance(s, dict)]
deps = [d.get("version") for d in man.get("dependencies", []) if d.get("name") == "interview"]
gf = man.get("version")
bad = []
if refs != [f"v{pin}"]:
    bad.append(f"marketplace interview ref {refs} != v{pin}")
if len(shas) != 1 or not re.fullmatch(r"[0-9a-f]{40}", str(shas[0])):
    bad.append(f"marketplace interview sha {shas} is not one 40-hex commit")
if deps != [pin]:
    bad.append(f"plugin.json interview dependency {deps} != {pin}")
if any(len(r) != 2 for r in ledger):
    bad.append("pin ledger rows must be '<goalforge version> <interview version>'")
elif not ledger or ledger[-1] != [gf, pin]:
    last = ledger[-1] if ledger else [None, None]
    why = ("goalforge version changed: append a ledger row for it" if last[1] == pin
           else "interview pin changed: bump goalforge and append a ledger row")
    bad.append(f"pin ledger last row {last} != {[gf, pin]}: {why}")
elif len({r[0] for r in ledger}) != len(ledger):
    bad.append("pin ledger lists a goalforge version twice: bump goalforge for a new pin")
sys.exit("; ".join(bad) or None)
PYEOF
)"; then
    printf '  interview pin: %s\n' "$found" >&2
    VIOLATIONS=$(( VIOLATIONS + 1 ))
  fi

  [ "$VIOLATIONS" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Section: pipe-search — no pipe into a grep that stops at the first match.
#
# Such a grep (-q, -m) closes the pipe early; the writer gets SIGPIPE, and under
# pipefail the search says "not found" about a text that is there. What counts,
# and what is not seen: header of PIPE_SEARCH_LINT. Fixtures hold the bad form on
# purpose and are left out; every other shell file of the two trees is read.
#
# The Python file is looked for only here, so that a copy of this file alone
# still runs every other section. SCANNED is the number of shell files read; when
# the Python file is missing or breaks, it stays at the number of files listed,
# and the section is a FAIL.
# ---------------------------------------------------------------------------
PIPE_SEARCH_LINT="scripts/pipe_search_lint.py"

lint_pipe_search() {
  local -a files=()
  local f
  while IFS= read -r -d '' f; do
    case "$f" in packages/goalforge/evals/fixtures/*|scripts/tests/fixtures/pipe-search/*) continue ;; esac
    files+=("$f")
  done < <(list_files packages/goalforge scripts)
  SCANNED=${#files[@]}
  [ "$SCANNED" -gt 0 ] || return 1

  local count rc=0
  count="$(python3 "$PIPE_SEARCH_LINT" "${files[@]}")" || rc=$?
  if ! [[ "$count" =~ ^[0-9]+$ ]]; then
    printf '  %s: missing or broken (exit %d)\n' "$PIPE_SEARCH_LINT" "$rc" >&2
    return 1
  fi
  SCANNED="$count"
  [ "$rc" -eq 0 ] && return 0
  printf '  right forms: grep -q P <<<"$text", grep -q P < <(command)\n' >&2
  return 1
}

# ---------------------------------------------------------------------------
# Section: shellcheck — no NEW shellcheck finding enters the repo's shell sources.
#
# Interim deterministic sensor (wayfind code-sensor-toolchain ticket-31): CI ran
# no shell linter although the repo is mostly shell. ZERO-NEW RATCHET over the
# findings that existed at registration, keyed by `<path>::<SC code>::<count>`
# in SHELLCHECK_BASELINE_FILE — line numbers are deliberately not part of the
# key, so unrelated edits do not churn it. Fails on (a) a (path, SC) pair whose
# count exceeds its baseline entry, and (b) a baseline entry whose count is now
# higher than reality (stale — shrink or delete it), same removal-only contract
# as the other baselines.
#
# SEVERITY FLOOR: warning (`shellcheck --severity=warning` — error + warning;
# info/style findings are out of scope). Scope: tracked *.sh under scripts/ and
# packages/. plugins/ is the generated mirror of packages/ (double-counting),
# and `fixtures/` trees hold deliberately-bad known-bad corpora for evals.
# Scan unit is the .sh file, so SCANNED is the file count.
#
# Regenerate the baseline (only to record accepted pre-existing debt):
#   bash scripts/ci-lints.sh --only shellcheck   # lists the offending pairs
#   see SHELLCHECK_BASELINE_FILE header for the one-liner.
# ---------------------------------------------------------------------------
SHELLCHECK_BASELINE_FILE="scripts/lint-baselines/shellcheck-baseline.txt"
SHELLCHECK_SEVERITY="warning"
# Findings are version-dependent (0.11 added SC2318/SC2319), so the baseline is
# only valid for ONE shellcheck release: its `# pinned-version: X` header line is
# the single source of truth, and the section fails closed on any other version.
# SHELLCHECK=<path> selects a specific binary (default: shellcheck on PATH).
SHELLCHECK="${SHELLCHECK:-shellcheck}"

# Usage: shellcheck_counts <file>... — prints `<path>::<SC>::<count>` lines, sorted.
shellcheck_counts() {
  "$SHELLCHECK" --severity="$SHELLCHECK_SEVERITY" -f gcc -- "$@" 2>/dev/null \
    | sed -nE 's/^([^:]+):[0-9]+:[0-9]+: [a-z]+: .*\[(SC[0-9]+)\]$/\1::\2/p' \
    | sort | uniq -c \
    | sed -E 's/^ *([0-9]+) (.*)$/\2::\1/' \
    | sort
}

lint_shellcheck() {
  command -v "$SHELLCHECK" >/dev/null 2>&1 \
    || die 2 "shellcheck not found ($SHELLCHECK) — refusing to report PASS"
  local pinned found
  pinned="$(sed -nE 's/^# pinned-version: *([0-9][0-9.]*).*$/\1/p' "$SHELLCHECK_BASELINE_FILE" 2>/dev/null | head -n1)"
  [ -n "$pinned" ] || die 2 "$SHELLCHECK_BASELINE_FILE has no '# pinned-version: X' header"
  found="$("$SHELLCHECK" --version 2>/dev/null | sed -nE 's/^version: *([0-9][0-9.]*).*$/\1/p' | head -n1)"
  [ "$found" = "$pinned" ] \
    || die 2 "shellcheck $pinned required, found ${found:-unknown} (set SHELLCHECK=<path> to a $pinned binary)"
  local -a files=()
  local f
  while IFS= read -r -d '' f; do
    case "$f" in */fixtures/*) continue ;; esac
    files+=("$f")
  done < <(list_files 'scripts/*.sh' 'packages/*.sh')
  SCANNED="${#files[@]}"
  [ "$SCANNED" -gt 0 ] || return 0

  local actual base key n bn bad=0
  actual="$(shellcheck_counts "${files[@]}")"
  base=""
  [ -f "$SHELLCHECK_BASELINE_FILE" ] \
    && base="$(grep -vE '^[[:space:]]*(#|$)' "$SHELLCHECK_BASELINE_FILE" | sort)"

  # Parse errors (SC1xxx) can never be baselined: shellcheck aborts the whole
  # file on one, hiding every other finding. SC1090/SC1091 (cannot follow a
  # sourced file) are not parse errors and stay baselinable.
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '  %s: SC1xxx parse error is not baselinable (%s)\n' "$SHELLCHECK_BASELINE_FILE" "$line" >&2
    bad=$(( bad + 1 ))
  done < <(printf '%s\n' "$base" | grep -E '::SC1[0-9]{3}::' | grep -vE '::SC109[01]::')

  # New or grown findings.
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key="${line%::*}"; n="${line##*::}"
    bn="$(printf '%s
' "$base" | awk -F'::' -v k="$key" '$1"::"$2==k{print $3; exit}')"
    if [ "${n}" -gt "${bn:-0}" ]; then
      printf '  %s: %s finding(s) of %s, baseline allows %s\n' \
        "${key%%::*}" "$n" "${key##*::}" "${bn:-0}" >&2
      bad=$(( bad + 1 ))
    fi
  done <<< "$actual"

  # Stale baseline entries (fixed debt must be removed from the baseline).
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    key="${line%::*}"; bn="${line##*::}"
    n="$(printf '%s
' "$actual" | awk -F'::' -v k="$key" '$1"::"$2==k{print $3; exit}')"
    if [ "${n:-0}" -lt "$bn" ]; then
      printf '  %s: baseline lists %s of %s but only %s remain — lower or delete the entry in %s\n' \
        "${key%%::*}" "$bn" "${key##*::}" "${n:-0}" "$SHELLCHECK_BASELINE_FILE" >&2
      bad=$(( bad + 1 ))
    fi
  done <<< "$base"

  VIOLATIONS="$bad"
  [ "$bad" -eq 0 ]
}

# ---------------------------------------------------------------------------
# Dispatcher
# ---------------------------------------------------------------------------
main() {
  local -a want=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --only)
        [ "$#" -ge 2 ] || die 2 "--only requires a section name"
        want+=("$2"); shift 2 ;;
      --only=*) want+=("${1#--only=}"); shift ;;
      -h|--help) usage; return 0 ;;
      *) die 2 "unknown argument: $1" ;;
    esac
  done

  [ "${#want[@]}" -gt 0 ] || want=("${SECTIONS[@]}")

  # --only is a SET: validate each name, drop repeats, keep registry order.
  local s
  for s in "${want[@]}"; do
    is_section "$s" || die 2 "unknown section: $s"
  done
  local -a run=()
  for s in "${SECTIONS[@]}"; do
    in_list "$s" "${want[@]}" && run+=("$s")
  done

  local ran=0 failed=0 status
  for s in "${run[@]}"; do
    SCANNED=0
    "lint_${s//-/_}"
    status=$?
    ran=$(( ran + 1 ))
    # Fail-closed per section: a lint that matched no file proves nothing.
    if [ "$SCANNED" -eq 0 ] \
       && ! in_list "$s" ${ALLOW_EMPTY_SECTIONS+"${ALLOW_EMPTY_SECTIONS[@]}"}; then
      die 2 "section $s scanned 0 items — refusing to report PASS"
    fi
    if [ "$status" -eq 0 ]; then
      printf 'section %s: PASS (%d items scanned)\n' "$s" "$SCANNED"
    else
      printf 'section %s: FAIL (%d items scanned)\n' "$s" "$SCANNED"
      failed=1
    fi
  done

  # Fail-closed: a run that matched no section is an error, not success.
  [ "$ran" -gt 0 ] || die 2 "no sections matched — refusing to report success"
  return "$failed"
}

main "$@"
