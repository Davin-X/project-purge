# Project Purge

**Understand developer disk usage. Change nothing.**

Project Purge is a macOS command-line tool that scans developer project and cache
locations and reports what it finds. This build is intentionally **read-only**:
it does not move, trash, delete, archive, or restore any file.

> Evidence first. Cleanup is not part of this MVP.

## What it does

- Scans common project and cache locations
- Detects `node_modules`, `Pods`, `target`, `build`, `dist`,
  Xcode `DerivedData`, and package caches
- Reports each finding's path, category, and **estimated** on-disk size
- Reports scan issues explicitly, including unreadable roots
- Outputs text or JSON for automation
- Lists older app copies and versioned installers as **read-only information**

Known limits:

- Hidden directories such as `.next`, `.turbo`, `.parcel-cache`, and `.nuxt`
  are not detected yet.
- Sizes use file-size metadata, skip hidden files, and do not yet account for
  allocated size, hard links, or APFS clones. Do not treat the total as space
  you can reclaim.

## Build

```sh
swift build
swift run project-purge --scan
```

The SwiftUI source in `Sources/ProjectPurgeApp` is prototype material. It is not
part of the Swift Package build and is not a shippable GUI.

## CLI

```sh
project-purge --scan
project-purge --scan --json
project-purge --version-shelf
project-purge --archived
```

`--scan` prints findings and exits `0` when it completed cleanly. If a root
cannot be read or an explicitly requested root does not exist, it prints the
affected path to stderr and exits `1`. JSON output is an object with `items` and
`issues` arrays, so failures are never serialized as an empty success.

`--version-shelf` reports older app copies and versioned installers. It is
informational only: nothing can be archived or restored. Like `--scan`, it
exits `1` and prints unreadable roots to stderr. Its JSON output is an object
with `candidates` and `issues` arrays.

## Disabled commands

`--clean`, `--archive`, and `--restore` are disabled. Running them prints an
explanation and exits non-zero. They cannot touch files.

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
