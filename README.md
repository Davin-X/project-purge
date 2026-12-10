# Project Purge

**Understand developer disk usage. Change nothing by default.**

Project Purge is a macOS app and command-line tool that scans developer cache
locations and project folders you point it at, then reports what it finds.
Scanning and planning are read-only. Cleaning moves only the build folders and
package caches you select to the macOS Trash; it never permanently deletes,
archives, or restores a file.

> Evidence first. Cleanup only on an explicit, revalidated selection.

## What it does

- Scans global developer caches and Xcode/container data by default; project folders
  are opt-in via `--root`
- Detects `node_modules`, `Pods`, `target`, `build`, `dist`, `.next`, `.turbo`,
  `.parcel-cache`, `.nuxt`, `.build`, `.gradle`, Python `.venv`/`venv`,
  `.xcarchive` bundles, Xcode `DerivedData`, package caches, AI tool caches,
  app logs, old VS Code and Cursor extension versions, AI agent git worktrees,
  simulator data, device support, and container data (Docker, OrbStack, Colima,
  Lima)
- Groups findings under their repository (a directory with a `.git` child)
- Reports each finding's path, category, evidence, and **estimated** allocated size
- Shows how long ago build folders were last worked on, and can filter by age
- Suppresses nested findings: a reported artifact owns its descendants
- Plans a move without touching files, then moves only what you explicitly select
- Revalidates identity, file count, and bytes immediately before each move
- Reports scan issues explicitly, including unreadable and missing explicit roots
- Outputs text or JSON for automation
- Lists older app copies and versioned installers as **read-only information**

Known limits:

- Sizes are estimated allocated bytes (`st_blocks * 512`). Hard links are counted
  once across a scan. APFS clones and shared extents are not detectable, so do
  not treat the total as space you can reclaim.
- Symlinks are never followed, in traversal or measurement. A root that is
  itself a symlink is reported as an issue; pass its target with `--root`.
- Traversal stops at `--max-depth` (default 12) and `--max-entries`
  (default 5,000,000, counted across the whole scan). Hitting either is reported and exits `1`.
- Age means the newest modification date of a regular file in the folder that
  holds a build-folder finding, ignoring build folders and `.git`. Package
  caches, unreadable folders, and runs that hit a limit have no age; they are
  hidden by every age filter except "Any age".
- Clean revalidation compares device, inode, creation date, file count, and
  estimated bytes. It is a coarse inventory check, not a per-file manifest, and
  a change between validation and the Trash move is still possible.

## Install

There are no prebuilt binaries yet. You need macOS 13 or later and Xcode or the
Swift 6 toolchain.

```sh
git clone https://github.com/Davin-X/project-purge.git
cd project-purge
swift build -c release
cp .build/release/project-purge /usr/local/bin/   # optional: put the CLI on your PATH
```

To build the app as `Project Purge.app`:

```sh
./scripts/build-app.sh
open ".build/app/Project Purge.app"   # or drag it into /Applications
```

The bundle is ad-hoc signed for your own Mac and built for its architecture
only. It is not notarized, so it is not meant to be copied to other Macs yet.

To update later, quit the app and run this. It pulls the latest code, rebuilds,
updates the copy in `/Applications` if you put one there, and opens the app.

```sh
./scripts/update-app.sh
```

**Project Purge → Check for Updates…** tells you when there is something newer.
It asks GitHub through git, from the folder the app was built in.

## Build and run from source

```sh
swift build
swift run project-purge --scan
swift run ProjectPurgeApp   # GUI: browse findings, move selected ones to the Trash
```

The SwiftUI app in `Sources/ProjectPurgeApp` is a real SwiftPM target. It scans
the default roots plus any project folders added with **File › Add Project
Folder…** (or in Settings), shows a storage bar by category, how full the disk is, has theme and settings buttons in the top bar, a scan count with a Cancel button, a filter for movable or review-only items, Select All for what can be moved (plus a checkbox on each project folder), a copyable look-only Terminal command in the details of some review-only items, findings with age (including a custom number of days, months or years) and scan warnings (hover a
finding for its evidence, or its **Review only** label for why it cannot move),
and labels all sizes as estimates. The Age menu shows any age, or only findings older than
1, 3, or 6 months. Changing the category, search, or age filter deselects
findings it hides. **Move to Trash…** lists every selected path and size for
confirmation, then runs the same checks as `--clean` (fresh rescan,
Review only items refused) before moving the selected findings to the Trash.

## CLI

```sh
project-purge [--scan] [--root PATH]... [--max-depth N] [--max-entries N] [--older-than DAYS] [--json]
project-purge --plan  --select PATH... [--root PATH]... [--json]
project-purge --clean --select PATH... --yes [--root PATH]... [--json]
project-purge --version-shelf [--json]
```

- With no `--root`, Project Purge scans the global developer locations:
  Xcode `DerivedData`, `Archives`, device support (iOS, watchOS, tvOS,
  visionOS), CoreSimulator `Devices`, Android SDK and emulators, Docker,
  OrbStack, Colima and Lima data, pnpm/npm/Yarn/Bun/Cargo/SwiftPM/CocoaPods/
  Gradle/Maven/Go/pip/Dart/NuGet caches, Homebrew and Playwright downloads, Rust
  toolchains, Claude, Codex and OpenCode caches, `~/Library/Logs`, old VS Code
  and Cursor extension versions, and `~/.cache`. Missing default roots are skipped silently. A
  default root macOS will not let it read is reported but does not block cleaning
  other findings; OrbStack data may need Full Disk Access.
- `--root PATH` is repeatable and **exclusive**: when present, only those roots
  are scanned. Missing explicit roots are reported as issues.
- Nested or duplicate roots are deduplicated: the outer root wins and the
  skipped root is reported as an issue, so bytes are never counted twice. A
  nested cache root that the outer scan would miss is kept and scanned on its own.
- If no configured root exists, the scan reports an issue instead of returning a
  silent empty success.
- A provider root (DerivedData, a package cache, simulator/device support, or
  container data) is reported as a single bucket finding rather than descended.
  `Archives` is a normal root, so each `.xcarchive` is its own finding.
- Findings inside a directory with a `.git` child get a `project` reference;
  nested repositories override the outer repository. Cache buckets are ungrouped.
- Text output shows each finding's age as "changed N ago". `--older-than DAYS`
  lists only findings that are at least that many days old; findings with an
  unknown age are excluded. It applies to `--scan` only.
- JSON items include `lastModified` as an ISO 8601 timestamp, or omit the key
  when the age is unknown.

### Plan and clean

`--plan` and `--clean` take one or more `--select PATH` values. Each path must
match exactly one current finding path reported by `--scan`; globs and "all" are
not accepted.

- `--plan` is read-only. It prints the selected findings, their identity, and
  their inventory (file count and estimated bytes), then exits. Plan-only paths
  are marked.
- `--clean` prints the same plan and refuses without `--yes`. On a TTY it also
  requires typing `yes`. On a non-TTY, `--yes` is the confirmation.
- Only build folders (for example `node_modules`, `target`), package caches, AI
  tool caches, old editor extension versions and
  `~/Library/Developer/Xcode/DerivedData` may be moved in this build. DerivedData is
  plan-only while Xcode or `xcodebuild` is running, and any other folder named
  `DerivedData` is always plan-only. Archives, simulator data, device
  support, container data, app logs, and AI agent worktrees (`.claude/worktrees`,
  which can hold uncommitted work) are plan-only. Toolchain/config homes that
  share the cache category (`~/.cargo`, `~/.m2/repository`, `~/.cache`,
  `~/.rustup`, `~/.pub-cache`, the Android SDK) are also plan-only because they
  can hold binaries and credentials, not just caches.
- A folder named `build`, `dist` or `target` is plan-only unless a project file
  (`package.json`, `Cargo.toml`, `pom.xml`, `build.gradle`, `pyproject.toml`,
  `CMakeLists.txt` and similar) sits beside it. The same goes for `.build`
  (needs `Package.swift`), `.gradle` (needs a Gradle build file) and `.venv` or
  `venv` (needs `requirements.txt`, `pyproject.toml`, `setup.py` or `Pipfile`; packages you installed by hand will not come back from
  those files). None of these count directly inside your home folder.
- Old editor extensions are only the versions VS Code (including Insiders),
  Cursor or Windsurf listed in their own `.obsolete` file. Installed extensions
  are never offered for moving, and the list is read again just before a move.
- A build folder with a git repository inside it is plan-only. SwiftPM's own
  dependency clones in `.build` do not count.
- A finding that is a git repository, or sits inside one, is plan-only if git
  tracks any file in it (for example a committed `dist/` in a GitHub Action, or
  committed `Pods/`). If git cannot be run or fails, the move is refused too.
- Immediately before each move, Project Purge rechecks the canonical path,
  device, inode, creation date, file count, and estimated bytes. A mismatch
  aborts that item, leaves it in place, and is reported as a failure. The app
  also refuses a folder that was replaced after you confirmed it.
- Moves use the macOS Trash only. There is no permanent-delete fallback. If the
  Trash move fails, the item is left in place and reported.
- A duplicate/unknown selection, a nested selection, a cancelled scan, a scan
  that hit the entry limit, or a scan issue on a selection, inside it, above it,
  or on a `--root` you passed blocks the whole clean before anything moves.
  Issues elsewhere in the scanned roots (an unreadable folder in another cache)
  and the depth limit do not block it.
- At the `yes` prompt, Ctrl-C exits immediately; nothing has moved yet.
- `--archive` and `--restore` remain disabled.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Scan clean, plan printed, or all selected items moved |
| 1 | Scan/plan issues or limits, blocked selection, revalidation abort, or a move failure |
| 130 | Cancelled with SIGINT; a partial report is still printed |
| 64 | Usage error, disabled command, or `--clean` without `--yes` (or without a typed `yes`) |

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
  "issues": [],
  "groups": []
}
```

Each item carries `identity` (stable across scans), `evidence`,
`estimatedAllocatedBytes`, `fileCount`, `category`, `path`, `detail`, an
optional `project` (`{ "name", "root" }`, omitted for cache buckets), and an
optional `lastModified` (omitted when the age is unknown).
`groups` aggregates items by project and is derived from them, so group sizes
never add to the item total. `scan.directoriesVisited` and `scan.entriesVisited`
include both traversal and size measurement, so cache-bucket scans do not report
zero entries. In JSON mode, stdout stays valid JSON; human-readable issues go to
stderr only in text mode.

`--plan --json` prints `{ schemaVersion, items, issues, cancelled }`, where each
item is `{ item, inventory }`. `--clean --json` prints one result object:
`{ schemaVersion, results, issues, cancelled }`, where each result carries
`path`, `category`, `outcome` (`moved` or `failed`), `message`, and an optional
`trashedPath`. A refused clean uses the same result shape, with every selected
item marked `failed` and the blocking issues listed.

### Version Shelf

`--version-shelf` reports older app copies and versioned installers (`.dmg`,
`.pkg`, `.xip` in Downloads). App sizes use the same allocated-bytes estimate
as the scan. It is
informational only: nothing can be archived or restored. Like `--scan`, it
exits `1` and prints unreadable roots to stderr. Its JSON output is an object
with `candidates` and `issues` arrays.

## Disabled commands

`--archive` and `--restore` are disabled. Running them prints an explanation and
exits `64`. They cannot touch files.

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
