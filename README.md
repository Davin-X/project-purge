# Project Purge

**Understand developer disk usage. Change nothing.**

Project Purge is a macOS command-line tool that scans developer cache locations
and project folders you point it at, then reports what it finds. This build is
intentionally **read-only**: it does not move, trash, delete, archive, or
restore any file.

> Evidence first. Cleanup is not part of this MVP.

## What it does

- Scans global developer caches by default; project folders are opt-in via `--root`
- Detects `node_modules`, `Pods`, `target`, `build`, `dist`, `.next`, `.turbo`,
  `.parcel-cache`, `.nuxt`, Xcode `DerivedData`, and package caches
- Reports each finding's path, category, evidence, and **estimated** allocated size
- Suppresses nested findings: a reported artifact owns its descendants
- Reports scan issues explicitly, including unreadable and missing explicit roots
- Outputs text or JSON for automation
- Lists older app copies and versioned installers as **read-only information**

Known limits:

- Sizes are estimated allocated bytes (`st_blocks * 512`). Hard links are counted
  once across a scan. APFS clones and shared extents are not detectable, so do
  not treat the total as space you can reclaim.
- Symlinks are never followed, in traversal or measurement.
- Traversal stops at `--max-depth` (default 12) and `--max-entries`
  (default 1,000,000). Hitting either is reported and exits `1`.

## Build

```sh
swift build
swift run project-purge --scan
```

The SwiftUI source in `Sources/ProjectPurgeApp` is prototype material. It is not
part of the Swift Package build and is not a shippable GUI.

## CLI

```sh
project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--json]
project-purge [--version-shelf|--archived] [--json]
```

- With no `--root`, Project Purge scans only global caches:
  `~/Library/Developer/Xcode/DerivedData`, `~/.npm`, `~/.cache`, `~/.cargo`,
  and `~/go/pkg/mod/cache`. Missing default roots are skipped silently.
- `--root PATH` is repeatable and **exclusive**: when present, only those roots
  are scanned. Missing explicit roots are reported as issues.
- Nested or duplicate roots are deduplicated: the outer root wins and the
  skipped root is reported as an issue, so bytes are never counted twice.
- If no configured root exists, the scan reports an issue instead of returning a
  silent empty success.
- `--root` pointing at a cache provider (DerivedData or one of the package
  caches) is reported as a single bucket finding rather than descended.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Scan completed with no issues and no limits hit |
| 1 | Scan completed but has issues (unreadable/missing roots) or hit a limit |
| 130 | Cancelled with SIGINT; a partial report is still printed |
| 64 | Usage error, or a disabled command |

### Output

Text mode prints findings plus a one-line estimation note. JSON is an object:

```json
{
  "schemaVersion": 1,
  "scan": {
    "roots": ["~/.npm"],
    "directoriesVisited": 12,
    "entriesVisited": 340,
    "cancelled": false,
    "limitsHit": [],
    "measurement": "allocated-estimate"
  },
  "items": [],
  "issues": []
}
```

Each item carries `identity` (stable across scans), `evidence`,
`estimatedAllocatedBytes`, `fileCount`, `category`, `path`, and `detail`.
`scan.directoriesVisited` and `scan.entriesVisited` include both traversal and
size measurement, so cache-bucket scans do not report zero entries.
In JSON mode, stdout stays valid JSON; human-readable issues go to stderr only
in text mode.

### Version Shelf

`--version-shelf` reports older app copies and versioned installers. It is
informational only: nothing can be archived or restored. Like `--scan`, it
exits `1` and prints unreadable roots to stderr. Its JSON output is an object
with `candidates` and `issues` arrays.

## Disabled commands

`--clean`, `--archive`, and `--restore` are disabled. Running them prints an
explanation and exits `64`. They cannot touch files.

## Tests

```sh
swift test
```

The tests use XCTest. A full Xcode toolchain is required; a Command Line
Tools-only install does not include XCTest. If `xcode-select` points at the
Command Line Tools, run SwiftPM with the Xcode developer directory:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```
