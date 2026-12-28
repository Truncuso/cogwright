"""Alignment-record checks for goalforge-validate.sh.

Spec C1 (goalforge-working-agreement), references/schema.md §Alignment record.
Kept out of goalforge-validate.sh so that script stays under the repo's 100KB
pre-commit limit; goalforge-validate.sh imports this module and turns the
returned findings into its own ERROR / WARN lines.

Pure functions: each returns findings, none prints or exits.
"""
from __future__ import annotations

import hashlib
import json
import re
from datetime import date
from pathlib import Path

# Order is the C1 field order; any other top-level key is an ERROR.
ALIGNMENT_FIELDS     = ('type', 'alignment_version', 'feature', 'created', 'work_mode',
                        'room', 'budget', 'metric', 'delivery')
ALIGNMENT_WORK_MODE  = {'build', 'solve', 'explore', 'taste'}
ALIGNMENT_COVERS     = {'hardened->ready'}
ALIGNMENT_LEVEL      = {'quick', 'normal', 'thorough', 'open', 'exact'}
ALIGNMENT_PACE       = {'finish-fast', 'use-available'}
ALIGNMENT_DELIVERY   = {'decided-alone', 'evidence-for-done'}
ISO_DURATION_RE      = re.compile(r'^P(?=\d|T\d)(\d+Y)?(\d+M)?(\d+W)?(\d+D)?'
                                  r'(T(?=\d)(\d+H)?(\d+M)?(\d+(\.\d+)?S)?)?$')

# The come_back.raised.kind enum lives in references/trace-events.md (the single
# source until come-backs.md exists); this file sits in scripts/, beside references/.
TRACE_EVENTS_MD = Path(__file__).resolve().parent.parent / 'references' / 'trace-events.md'

WARN_HUMAN_REQUIRED = ('human_required holds the gate, but names no come-back id; '
                       'the form is "<come-back id>: <reason>"')


def _in_enum(value, enum):
    return isinstance(value, str) and value in enum


def check_alignment(fm: dict) -> list[tuple[str, str]]:
    """alignment.md (spec C1): every field present, every enum known, no other
    top-level key. Approval fields are named apart: approval lives only in the
    alignment.approved trace row, never in the file.

    Returns (message, suggestion) ERROR findings; suggestion may be ''."""
    errs: list[tuple[str, str]] = []

    def err(msg, suggest=""):
        errs.append((msg, suggest))

    def bad(field, value, allowed):
        err(f"`{field}: {value}` is not valid", f"Use one of: {', '.join(sorted(allowed))}")

    for key in fm:
        if key in ALIGNMENT_FIELDS:
            continue
        if str(key).lower().startswith('approv'):
            err(f"`{key}` is an approval field; alignment.md carries none "
                "(approval lives only in the alignment.approved trace row)",
                f"Remove `{key}`; approve with goalforge-alignment.sh approve")
        else:
            err(f"`{key}` is not an alignment field "
                f"(allowed: {', '.join(ALIGNMENT_FIELDS)})",
                f"Remove `{key}`")
    for field in ALIGNMENT_FIELDS:
        if field not in fm:
            err(f"missing required field `{field}`",
                f"Add `{field}:` to the frontmatter of alignment.md")

    if 'type' in fm and fm['type'] != 'alignment':
        err(f"`type: {fm['type']}` is not valid", "Set `type: alignment`")
    v = fm.get('alignment_version')
    if 'alignment_version' in fm and not (isinstance(v, int) and not isinstance(v, bool) and v >= 1):
        err(f"`alignment_version: {v}` must be an integer >= 1")
    f = fm.get('feature')
    if 'feature' in fm and not (isinstance(f, str) and f.strip()):
        err("`feature` must be a non-empty string")
    c = fm.get('created')
    if 'created' in fm and not (isinstance(c, date)
                                or (isinstance(c, str) and re.fullmatch(r'\d{4}-\d{2}-\d{2}', c))):
        err(f"`created: {c}` must be an ISO date (YYYY-MM-DD)")
    if 'work_mode' in fm and not _in_enum(fm['work_mode'], ALIGNMENT_WORK_MODE):
        bad('work_mode', fm['work_mode'], ALIGNMENT_WORK_MODE)

    room = fm.get('room')
    if 'room' in fm:
        covers = room.get('covers') if isinstance(room, dict) else None
        if not isinstance(room, dict) or 'covers' not in room:
            err("missing required field `room.covers`", "Write `room: {covers: [...]}` ([] = no room)")
        elif not isinstance(covers, list):
            err("`room.covers` must be a list")
        else:
            for item in covers:
                if not _in_enum(item, ALIGNMENT_COVERS):
                    bad('room.covers', item, ALIGNMENT_COVERS)

    budget = fm.get('budget')
    if 'budget' in fm:
        if not isinstance(budget, dict):
            err("`budget` must be a mapping {level, estimate, pace}")
        else:
            for sub in ('level', 'estimate', 'pace'):
                if sub not in budget:
                    err(f"missing required field `budget.{sub}`")
            if 'level' in budget and not _in_enum(budget['level'], ALIGNMENT_LEVEL):
                bad('budget.level', budget['level'], ALIGNMENT_LEVEL)
            if 'pace' in budget and not _in_enum(budget['pace'], ALIGNMENT_PACE):
                bad('budget.pace', budget['pace'], ALIGNMENT_PACE)
            est = budget.get('estimate')
            if 'estimate' in budget:
                if not isinstance(est, dict):
                    err("`budget.estimate` must be a mapping {elapsed, tokens}")
                else:
                    el = est.get('elapsed')
                    if not (isinstance(el, str) and ISO_DURATION_RE.match(el)):
                        err(f"`budget.estimate.elapsed: {el}` must be an ISO-8601 duration",
                            "Example: PT6H")
                    if 'tokens' not in est:
                        err("missing required field `budget.estimate.tokens` (integer or null)")
                    else:
                        tk = est['tokens']
                        if tk is not None and not (isinstance(tk, int) and not isinstance(tk, bool) and tk >= 0):
                            err(f"`budget.estimate.tokens: {tk}` must be a non-negative integer or null")

    if 'metric' in fm and fm['metric'] is not None:
        m = fm['metric']
        if not (isinstance(m, dict)
                and all(isinstance(m.get(k), str) and m.get(k).strip() for k in ('command', 'target'))):
            err("`metric` must be null or a mapping {command, target} of non-empty strings")

    if 'delivery' in fm:
        d = fm['delivery']
        if not isinstance(d, list):
            err("`delivery` must be a list")
        else:
            for item in d:
                if not _in_enum(item, ALIGNMENT_DELIVERY):
                    bad('delivery', item, ALIGNMENT_DELIVERY)
    return errs


_come_back_ids: set[str] | None = None


def come_back_ids() -> set[str]:
    """The come_back.raised.kind enum from references/trace-events.md. Empty when
    it cannot be read: the WARN that needs it then stays silent rather than guessing."""
    global _come_back_ids
    if _come_back_ids is None:
        ids: set[str] = set()
        try:
            lines = TRACE_EVENTS_MD.read_text(encoding='utf-8').split('\n')
            start = next(i for i, l in enumerate(lines) if l.strip() == '```json')
            end = next(j for j in range(start + 1, len(lines)) if lines[j].strip() == '```')
            for branch in json.loads('\n'.join(lines[start + 1:end])).get('oneOf', []):
                props = branch.get('properties', {})
                if props.get('type', {}).get('const') == 'come_back.raised':
                    ids = set(props['kind']['enum'])
        except (OSError, StopIteration, ValueError, KeyError):
            ids = set()
        _come_back_ids = ids
    return _come_back_ids


_approved_cache: dict[str, bool] = {}


def newest_approved_sha(feature_dir: Path) -> str | None:
    """sha256 of the newest alignment.approved row in the feature's trace log;
    None when the log is unreadable or holds no such row."""
    try:
        log_lines = (feature_dir / 'trace-events.jsonl').read_text(encoding='utf-8').split('\n')
    except OSError:
        return None
    newest = None
    for line in log_lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if _is_approval(row):
            newest = row['sha256']
    return newest


_SHA256 = re.compile(r'[0-9a-f]{64}')


def _is_approval(row) -> bool:
    """A row as goalforge-alignment.sh approve writes it: type, feature, covers,
    reply and a 64-hex sha256. Any other row is ignored."""
    return (isinstance(row, dict) and row.get('type') == 'alignment.approved'
            and all(k in row for k in ('feature', 'covers', 'reply'))
            and isinstance(row.get('sha256'), str) and _SHA256.fullmatch(row['sha256']) is not None)


def come_back_named(value, ids: set[str]) -> str | None:
    """The come-back id a human_required value names, or None. Matches the whole
    value or its leading token (split on ':' or whitespace), case-insensitively."""
    if not isinstance(value, str):
        return None
    lowered = {i.lower(): i for i in ids}
    text = value.strip().lower()
    lead = re.split(r'[:\s]', text, maxsplit=1)[0]
    for candidate in (text, lead):
        if candidate in lowered:
            return lowered[candidate]
    return None


def alignment_approved(feature_dir: Path) -> bool:
    """Approved alignment: alignment.md exists and its sha256 equals the newest
    alignment.approved row of the feature's trace log."""
    key = str(feature_dir)
    if key not in _approved_cache:
        approved = False
        align = feature_dir / 'alignment.md'
        if align.is_file():
            sha = hashlib.sha256(align.read_bytes()).hexdigest()
            approved = newest_approved_sha(feature_dir) == sha
        _approved_cache[key] = approved
    return _approved_cache[key]


def human_required_set(value) -> bool:
    """Does this YAML value of human_required hold the gate? Unset is absent, empty
    or null; false, a number, a list, a mapping and any text are set. The one
    definition for --mode room, --mode auto and the WARN below."""
    return value is not None and value != ''


def human_required_warning(fm: dict, feature_dir: Path) -> str | None:
    """WARN text when a WP's human_required is set but names no come-back id. The value
    holds the gate all the same; the WARN teaches the form. Scoped to features with an
    approved alignment; None otherwise."""
    hr = fm.get('human_required')
    if not human_required_set(hr):
        return None
    ids = come_back_ids()
    if not ids or not alignment_approved(feature_dir):
        return None
    values = hr if isinstance(hr, list) and hr else [hr]
    if any(come_back_named(v, ids) is None for v in values):
        return WARN_HUMAN_REQUIRED
    return None
