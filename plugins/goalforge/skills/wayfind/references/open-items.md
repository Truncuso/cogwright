# Open-items view (wayfind-open-items.sh)

Read-only view across every wayfind map: what is open, what is stuck, and what has
no ticket yet. It reuses `wayfind-status.sh` (one call per root) and
`wayfind-frontier.sh` (one call per active effort) for every sibling value and adds
three age checks plus the map's own Loose items table. It writes nothing.

```
bash "${CLAUDE_PLUGIN_ROOT}/skills/wayfind/scripts/wayfind-open-items.sh" [--json] [--claim-days N]
     [--ticket-days N] [--loose-days N] [<PLANS_ROOT>...]
```

## Roots

Roots come from the arguments, else from `SDD_PLANS_DIR`. There is no git-root or
`~/.claude/plans` fallback: resolve `<PLANS_ROOT>` per the goalforge
`references/schema.md` and pass it. Only active maps (`working`, `charting`) are
viewed; a `graduated` map is not open work.

## Loose items convention

Work that has no ticket yet goes in the map's own body, under the heading
`## Loose items`, as a table:

```
## Loose items

| item | since | next |
|---|---|---|
| draft the intake note | 2026-06-01 | ask the owner for the format |
```

- `since` is `YYYY-MM-DD`, the day the item was noticed.
- One row per piece of work. A row leaves the table when it becomes a ticket or is done.
- The section runs to the next level-1 or level-2 heading (`# ` or `## `). `validate-map.sh` ignores it.
- Cells are split on unescaped pipes; write a literal pipe inside a cell as `\|`.
- A row with no valid `since` (or not three cells) is reported as a per-map
  `warnings[]` entry and skipped; it never aborts the scan.

## Output

`--json` prints one object; the default is a markdown rendering of the same data.

```json
{"roots": ["<as given>"], "thresholds": {"claim_days": 7, "ticket_days": 30, "loose_days": 30},
 "maps": [{"root": "<as given>", "slug": "alpha", "status": "working", "open": 2,
           "frontier": ["ticket-01-x"], "blocked": [{"ticket": "ticket-02-y", "waiting_on": ["ticket-01"]}],
           "claimed": [{"ticket": "ticket-03-z", "by": "s1", "age_days": 15}], "converged": false,
           "old_claims": ["ticket-03-z"], "old_tickets": [{"ticket": "ticket-01-x", "age_days": 76, "source": "git"}],
           "loose": [{"item": "...", "since": "2026-06-01", "next": "...", "age_days": 45, "old": true}],
           "warnings": []},
          {"root": "<as given>", "slug": "broken", "error": "..."}]}
```

If `wayfind-status.sh` itself fails for a whole root, that root yields one entry
`{root, slug: "", error}` and the other roots are still scanned.

`open` comes from `wayfind-status.sh`; `frontier`, `blocked`, `claimed` and
`converged` from `wayfind-frontier.sh`, verbatim. A malformed effort degrades to
`{root, slug, error}` and never hides the others.

## Thresholds

All comparisons are strictly greater than.

| flag | default | flags |
|---|---|---|
| `--claim-days` | 7 | a claim older than N days, from `claimed[].age_days` (`old_claims`) |
| `--ticket-days` | 30 | an open ticket with no change for more than N days (`old_tickets`) |
| `--loose-days` | 30 | a Loose items row with `since` older than N days (`old`) |

Idle age of an open ticket is the days since the last commit touching its file when
the file is tracked and unmodified (`source: "git"`), else the file mtime
(`source: "mtime"`). mtime is used only for untracked or locally modified files; a
copy or extract resets it, so an mtime age may understate idleness. The markdown
rendering labels the source.
`WAYFIND_NOW=YYYY-MM-DD` pins "now", as for the sibling scripts.

## Exit codes

| code | meaning |
|---|---|
| 0 | a view was produced; age findings never change the exit code |
| 2 | usage, a missing root, or no root argument and `SDD_PLANS_DIR` unset |
| 3 | every given root exists but none holds a `<slug>/wayfind/map.md` |

`--self-test` follows the sibling contract: 0 all cases pass, 1 a case failed.
