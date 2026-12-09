# Project Purge — Batch 3 Scope

**Status:** Implemented (Batch 3)
**Parent:** `docs/history/BUILD_DECISIONS.md` → Batch 3
**Prerequisite:** Batch 2 complete (`d3131a7`); scan/measurement gates green

## Goal

Add a dry-run plan and a guarded execute path that moves selected findings to
the macOS Trash. Nothing is ever permanently unlinked. `--archive` and
`--restore` stay disabled.

## Hard safety invariants

1. `--plan` is read-only and never moves a file.
2. `--clean` requires explicit, repeatable `--select PATH`; there is no
   "clean everything" shorthand.
3. Every selected finding is revalidated immediately before its move:
   canonical path, device, inode, creation date, file count, and estimated
   bytes must match the plan. Any mismatch aborts that item.
4. Only `FileManager.trashItem(at:resultingItemURL:)` may move a finding. There
   is no `removeItem`/`unlink` fallback; if Trash fails, the item is reported as
   failed and left in place.
5. Trash never runs if a selected path is a parent or child of another selected
   path (nested selection) or if any selected path is not a current finding.
6. Cancellation (SIGINT) stops before the next move; already-moved items are
   reported as moved, and the exit code is `130`.
7. Partial failures are listed per item and never hidden behind a success code.

## CLI (proposed)

```sh
project-purge --plan  --select PATH... [--root PATH]... [--max-depth N] [--max-entries N] [--json]
project-purge --clean --select PATH... [--yes] [--root PATH]... [--max-depth N] [--max-entries N] [--json]
```

- `--plan` scans, matches each `--select` to exactly one current finding, prints
  the plan, and exits `0`. A selection that matches nothing is an issue (`1`).
- `--clean` prints the same plan and refuses unless `--yes` is present; on a TTY
  it also requires typing `yes`.
- `--select` matches the canonical `item.path` reported by `--scan`. No globs,
  no prefixes, no "all".
- `--archive` and `--restore` remain disabled with exit `64`.

### Plan output

Text: one block per selected finding with path, category, size, identity, and
the pre-move inventory fingerprint.

JSON: `{ schemaVersion, items, issues, cancelled }`, where each item is
`{ item, inventory: { fileCount, estimatedAllocatedBytes } }`. Text and JSON
use the same plan data.

### Clean result output

JSON: `{ schemaVersion, results, issues, cancelled }`, where each result carries
`path`, `category`, `outcome` (`moved` or `failed`), `message`, and an optional
`trashedPath`. A refused clean uses the same shape with every selected item
marked `failed`.

## Revalidation

For each selected finding, immediately before moving:

1. Confirm the canonical path still exists and is a directory.
2. Compare device, inode, and creation date from `FindingIdentity`.
3. Re-measure the subtree and compare file count and estimated bytes with the
   plan. A change aborts the item before anything moves.
4. Reject selections that are nested inside one another during planning.

This is a coarse inventory check, not a per-file manifest. That limit is
documented in output and README.

## Trash

- `FileManager.default.trashItem(at:resultingItemURL:)` only.
- If the volume has no Trash or the move fails, record the failure and continue
  with the next item.
- Report the resulting Trash URL when available.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Plan printed, or all selected items moved |
| 1 | Missing/ambiguous selection, revalidation abort, or one or more move failures |
| 130 | Cancelled by SIGINT |
| 64 | Usage error, disabled command, or `--clean` without `--yes` |

## Tests

- Injectable file-operation boundary: tests never touch the real Trash.
- `--plan` calls no mover and changes nothing.
- `--clean` without `--yes` refuses with `64`.
- Path selected twice, nested selections, and unknown paths are rejected.
- Scan issues from the plan scan block clean before anything moves.
- Identity/inventory change between plan and execute aborts the move.
- Mover failure produces a per-item failure and exit `1`.
- Cancellation stops before the next item and exits `130`, including during
  revalidation.
- Toolchain/config provider roots (`~/.cargo`, `~/.m2/repository`) are plan-only.
- Search the source for `removeItem`/`unlink` in the execute path; none allowed.

## Out of scope

- Permanent deletion, empty-Trash, archive, restore, or scheduled cleanup.
- GUI cleanup actions.
- Per-file selection; findings are directory-level.
- Docker/simulator/Xcode process detection.

## Decisions

1. Selection is repeatable `--select PATH` with identity and inventory
   revalidation.
2. `--clean` requires `--yes`; a TTY also requires typing `yes`.
3. Execute only `.buildFolder` and `.packageCache`. Xcode caches, archives,
   simulator data, device support, and Docker data are plan-only. Provider
   roots that hold toolchain binaries or credentials (`~/.cargo`,
   `~/.m2/repository`) stay plan-only even though they share `.packageCache`.
4. Production uses `FileManager.trashItem` only, behind a `TrashMoving`
   protocol so tests never touch the real Trash.
