# Project Purge — Batch 2 Scope

- **Status:** Implemented (Batch 2)
- **Parent:** `docs/history/BUILD_DECISIONS.md` → Batch 2
- **Prerequisite:** Batch 1 complete (bounded traversal, measurement, stable identity)

## Goal

Add the MVP developer detector families and project grouping, still read-only.
No cleanup, plan, execute, archive, or restore behavior.

## Definition of done

- [x] Each new detector has a positive and a negative test.
- [x] Project groups are aggregations of existing findings; no project-level
      finding is added, so totals do not double-count.
- [x] Text and JSON both report detector evidence and project ownership.
- [x] Docker data is reported from the filesystem only; no `docker` command is
      executed and no Docker state is changed.
- [x] `swift test` stays green (XCTest, temp fixtures).

## Detectors

### Name-based (`DefaultDetector`, during traversal)

| Folder name | Category |
|---|---|
| `node_modules`, `Pods`, `target`, `build`, `dist`, `.next`, `.turbo`, `.parcel-cache`, `.nuxt` | `.buildFolder` |
| `DerivedData` | `.xcodeCache` |
| `.xcarchive` | `.xcodeArchive` |

`~/.git` stays pruned. A reported artifact still owns its descendants.

### Root providers (`RootProviders`, replacing `CacheProviders`)

| Provider | Path | Category |
|---|---|---|
| npm | `~/.npm` | `.packageCache` |
| pnpm | `~/Library/pnpm/store` | `.packageCache` |
| Yarn | `~/Library/Caches/Yarn`, `~/.yarn/berry/cache` | `.packageCache` |
| Cargo | `~/.cargo` | `.packageCache` |
| SwiftPM | `~/Library/Caches/org.swift.swiftpm` | `.packageCache` |
| Gradle | `~/.gradle/caches` | `.packageCache` |
| Maven | `~/.m2/repository` | `.packageCache` |
| Go | `~/go/pkg/mod/cache` | `.packageCache` |
| Xcode DerivedData | `~/Library/Developer/Xcode/DerivedData` | `.xcodeCache` |
| CoreSimulator | `~/Library/Developer/CoreSimulator/Devices` | `.simulatorData` |
| DeviceSupport | `~/Library/Developer/Xcode/iOS DeviceSupport` | `.deviceSupport` |
| Docker | `~/Library/Containers/com.docker.docker`, `~/Library/Group Containers/group.com.docker` | `.containerData` |

Root providers are reported as one bucket finding (exclusive `--root`
unchanged). Archives are **not** a bucket: `~/Library/Developer/Xcode/Archives`
is a normal root, so each `.xcarchive` is its own finding.

## Categories

One category per developer family:

- `.xcodeArchive = "Xcode archive"`
- `.simulatorData = "Simulator data"`
- `.deviceSupport = "Device support"`
- `.containerData = "Container data"`

Existing `.buildFolder`, `.packageCache`, and `.xcodeCache` are unchanged.
Simulator devices and DeviceSupport are still one bucket each.

## Project grouping

- A repository root is a directory whose children include `.git` (directory or
  worktree file). Nested repos override the outer repo.
- While traversing, each stack entry carries the current project reference.
- Each `PurgeItem` gains an optional `project`:

```json
"project": { "name": "myapp", "root": "/Users/me/code/myapp" }
```

- `PurgeScanSummary` gains `groups: [ScanGroup]`:

```json
{
  "name": "myapp",
  "root": "/Users/me/code/myapp",
  "estimatedAllocatedBytes": 2520000000,
  "itemCount": 3
}
```

- `groups` is derived from items only. Invariant: for every group, its size is
  the sum of its member items; no group is itself an item. Cache findings omit
  `project` and are not grouped in this batch.

## Output

- Text: item lines gain a short evidence line and `project: <name>` when known;
  a `Projects:` summary prints each group name, size, and root.
- JSON: `schemaVersion` stays `1` plus the new `groups` array and `project`
  fields (additive). Item `evidence` is unchanged.
- Docker findings are labelled `.containerData` and carry evidence
  `configured Docker data root`.

## Default roots (decided)

All global developer caches and Xcode/Docker data above are in the default root
set, plus `~/Library/Developer/Xcode/Archives` (traversed so each archive is a
finding). Project folders stay opt-in via `--root`; missing defaults are still
skipped (one issue only when no root at all exists).

## Tests

- Detector: every name rule matches, unrelated names do not.
- Providers: every path above maps to the expected provider/category; unrelated
  paths return nil.
- Project grouping: `.git` repo with `node_modules` + `target` → both items carry
  the project, one group, group size equals member sum, total size unchanged,
  and no item exists at the repo root.
- Nested repo: inner `.git` assigns its findings to the inner project.
- Docker: container path yields `.containerData`; no `Process`/CLI usage.
- Archives: a `.xcarchive` under an `Archives` root is reported per archive.

## Out of scope

- Cache grouping by provider (project grouping only this batch).
- Version Shelf integration into `--scan`.
- Docker prune/inspect, simulator boot/delete, or any mutation.
- GUI work beyond keeping the prototype compiling.

## Decisions

1. Default roots include all global caches plus Xcode and Docker data.
2. One category per developer family (archives, simulator, device support,
   containers split out; build/package/Xcode cache unchanged).
3. Output is a top-level `groups` array plus an optional `project` on items.
4. Simulator and DeviceSupport are one bucket each.
