# Project Purge — Batch 1 Scope

- **Status:** Implemented (Batch 1)
- **Parent:** `docs/history/BUILD_DECISIONS.md` → Batch 1
- **Prerequisite:** Batch 0 complete (read-only product, no mutation paths, XCTest wired)

## Goal

Turn the read-only scanner into a trustworthy, bounded, deterministic
measurement foundation. Still read-only. No cleanup, plan, or execute work.

## Definition of done

Mapped to the parent acceptance criteria:

- [ ] Deterministic scans over temporary fixtures
- [ ] No overlapping reported totals (a reported artifact owns its descendants)
- [ ] Every skipped or unreadable root has an explicit reason
- [ ] Estimated allocated size: hidden files included, hard links counted once
- [ ] Stable finding identity (canonical path + device/inode + creation date)
- [ ] Bounded traversal: depth/work limits, cancellation, progress, symlink policy
- [ ] Detector rules independent from traversal and measurement
- [ ] CLI root selection with documented defaults; never scans all of `$HOME`
- [ ] `swift test` green with XCTest under a full Xcode toolchain

## In scope

1. Configured roots + repeatable CLI `--root`.
2. Bounded traversal, progress, cancellation, symlinks, partial-scan warnings.
3. Stable identity, allocated-size estimate, hard-link dedupe, nested suppression.
4. Detector / traversal / measurement separation.
5. Temporary-fixture XCTest suite.

## Out of scope

- Batch 2 detectors and project grouping (Docker, simulators, DeviceSupport,
  `.xcarchive`, Gradle/Maven, repo grouping). Keep only the current detector
  names, reorganized.
- Any cleanup, plan, execute, Trash, archive, or restore behavior.
- GUI work beyond keeping the prototype compiling against the new identity type.
- Spotlight/FSEvents, background monitoring, config files.

## Decisions

### Roots

- `--root PATH` is repeatable; when present, those roots are **exclusive**.
- Explicit roots are canonicalized; a missing explicit root is a `ScanIssue`.
- Defaults (no `--root`) are global caches only:
  - `~/Library/Developer/Xcode/DerivedData`
  - `~/.npm`
  - `~/.cache`
  - `~/.cargo`
  - `~/go/pkg/mod/cache`
- Remove from defaults: `~/Development`, `~/Developer`, `~/Projects`, `~/code`,
  `~/Code`, `~/src`, and the monolithic `~/Library/Caches`.
  Rationale: no guessing project layouts; `~/Library/Caches` is a mixed,
  non-developer bucket. Users opt in with `--root`.
- Symlinks are never followed; symlinked directories are skipped silently
  (not an error). Document this.

### Traversal

- Explicit stack (DFS), not recursive `contentsOfDirectory`.
- Limits: `--max-depth` (default 12), `--max-entries` (default 1,000,000).
  Hitting a limit adds an entry to `scan.limitsHit`.
- Include hidden files (no `.skipsHiddenFiles`) for traversal and measurement.
- Keep prune names (`.git`, `.venv`, `venv`, `vendor`, `Library`,
  `Applications`) but only when descending; an explicit root is always scanned.
- On detector match: record the finding, measure it, and **do not descend**
  into it (nested suppression).
- Cancellation checked every 256 entries and per directory; partial report is
  returned with `scan.cancelled = true`.
- Progress callback: `ScanProgress { directoriesVisited, entriesVisited,
  findings, currentPath }`, throttled (~100 ms). CLI prints to stderr only;
  JSON stdout stays clean.

### Detectors

- `ArtifactDetector` is pure: directory name in, `DetectorMatch?` out. No
  filesystem access.
- `DefaultDetector` keeps the currently reachable names:
  - `node_modules`, `Pods`, `target`, `build`, `dist` → `.buildFolder`
  - `DerivedData` → `.xcodeCache`
- Hidden names (`.next`, `.turbo`, `.parcel-cache`, `.nuxt`) return once this
  batch's hidden-entry traversal lands.
- Cache-provider roots (when passed via `--root`) are reported as bucket
  findings with category `.packageCache` / `.xcodeCache`. Remove the ad-hoc
  path-string matching currently in `addCacheItem`.
- Each finding carries an `evidence` string (for example
  ``matched folder name `node_modules` ``).

### Measurement

- Use `lstat` (`Darwin.stat`) per file: `st_dev`, `st_ino`, `st_nlink`,
  `st_blocks`.
- `estimatedAllocatedBytes = st_blocks * 512`; this is an estimate, not a
  guarantee. Fall back to `totalFileAllocatedSizeKey` only if needed.
- Dedupe hard links by `(st_dev, st_ino)` across the whole scan; count once.
- Do not follow symlinks while measuring.
- Disclose limits in output: APFS clones/shared extents are not detectable via
  `stat`, and some network volumes report unreliable block counts.
- Record `fileCount` per finding.

### Identity

- `FindingIdentity` = canonical path (`standardizedFileURL` +
  `resolvingSymlinksInPath`) + device + inode + creation date (optional).
- `PurgeItem.id` becomes `FindingIdentity` (Hashable) instead of a random
  `UUID`; unchanged objects keep the same id across scans.
- The SwiftUI prototype changes `Set<UUID>` to `Set<FindingIdentity>`; it is
  still not part of the SwiftPM build. Preserving selection across rescans is
  a GUI concern (Batch 4); Core only guarantees stable ids.

### Output contract

- Keep the existing `items` / `issues` keys to limit churn; add
  `schemaVersion` and a `scan` object to the JSON report.
- New item fields: `identity`, `evidence`, `estimatedAllocatedBytes`,
  `fileCount`, `detail`, `category`. Keep `sizeBytes` out of the model or alias
  it clearly as the estimate.
- `scan`: `roots`, `directoriesVisited`, `entriesVisited`, `cancelled`,
  `limitsHit`, `measurement: "allocated-estimate"`.
- Text mode prints estimated sizes plus a one-line limitations note.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Scan completed with no issues |
| 1 | Scan completed with issues (partial/unreadable) or limits hit |
| 130 | Cancelled by SIGINT; partial report still emitted |
| 64 | Usage error |

### CLI

```text
project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--json]
project-purge [--version-shelf|--archived] [--json]
```

- `--clean`, `--archive`, `--restore` remain hard-disabled (exit 64).
- `--version-shelf` and `--archived` remain read-only and unchanged.
- SIGINT cancels and exits 130.

## Test matrix (XCTest, temp fixtures)

| Area | Test | Assertion |
|---|---|---|
| Detector | each rule matches / non-match | pure name → kind/category |
| Identity | same path twice | identical `FindingIdentity` |
| Identity | file replaced | id changes (inode/creation) |
| Identity | symlinked path | canonical path resolved |
| Traversal | nested `target/build` | only `target` reported |
| Traversal | `--max-depth` | deeper match not reported |
| Traversal | `--max-entries` | stops, `limitsHit` set |
| Traversal | symlink to outside dir | not followed |
| Measurement | hidden file | included in size |
| Measurement | two hard links | counted once |
| Measurement | symlink target | not counted |
| Issues | missing explicit root | `ScanIssue` with path |
| Issues | unreadable root | `ScanIssue`; skip if `geteuid() == 0` |
| Cancellation | cancel mid-scan | `cancelled = true`, partial items |
| Report | JSON | `schemaVersion`, `scan`, `items`, `issues` present |
| Report | ordering | deterministic by size desc, then path |

## File plan

- New: `FindingIdentity.swift`, `Detectors.swift`, `ScanConfiguration.swift`,
  `Measurement.swift`.
- Rewrite: `Scanner.swift` into exit-stack traversal + suppression + progress +
  cancellation, delegating to detectors and measurement.
- Update: `Sources/project-purge/main.swift` (args, SIGINT, progress, exit
  codes, JSON).
- Update: `Sources/ProjectPurgeApp/main.swift` identity type only.
- Tests: split into `DetectorTests.swift`, `IdentityTests.swift`,
  `TraversalTests.swift`, `MeasurementTests.swift`, `ReportTests.swift`;
  keep the existing `ProjectPurgeCoreTests` suite name working.
- Update `README.md`: roots, limits, exit codes, estimation limits.

## Risks / open questions

1. Default-root change removes project-folder guesses and `~/Library/Caches`.
   Confirm this is acceptable; otherwise keep them opt-in via `--root`.
2. APFS clones cannot be detected cheaply; totals stay estimates. Disclose.
3. Hitting `--max-entries` could hide findings; surface it and exit 1.
4. TCC/Full Disk Access failures are reported as issues, not empty success.
5. `st_blocks` may be unreliable on network volumes; disclose.
6. Cancellation exit code 130 is proposed; confirm or use 2.
7. Keeping the `items` JSON key instead of renaming to `findings` is a
   churn-reduction choice; confirm.

## Handoff

Implement Batch 1 only. Do not add Batch 2 detectors, project grouping, or any
mutation path. Run:

```sh
DEVELOPER_DIR=<Xcode.app>/Contents/Developer swift test
```

Report changed files, tests run, deviations, and unverified behavior.
