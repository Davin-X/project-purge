# Project Purge — Build Decisions

**Status:** Approved product and architecture direction  
**Decision date:** 2026-12-09  
**Audience:** implementation agents and reviewers

## Decision

Build Project Purge first as a **read-only, evidence-producing CLI reporter**.
Do not ship cleanup, app archiving, or restore actions in this MVP. The current
scanner and Version Shelf are prototypes, not a safe deletion foundation.

The product promise is:

> Understand what is using developer disk space before deciding what to do.

The differentiator is verifiable evidence and reversible operations—not a
larger list of folders to delete.

## Review findings: disposition

The supplied senior review is substantially correct. Address the risks before
expanding cleanup capability.

| Finding | Decision |
|---|---|
| Name-based “Safe” classification | Remove it. No finding is presumed safe because its folder name matches a rule. The reporter labels findings **Detected** and gives evidence. |
| Path-only trash/archive operations | Disable in the MVP. Any later executor must revalidate object identity and contents immediately before acting. |
| Fixed scan roots and silently skipped errors | Replace with explicitly selected/configurable roots and visible per-root scan status. Do not silently turn permission failures into an empty result. |
| Nested findings and overlapping sizes | Enforce non-overlapping findings. When a parent artifact is reported, do not also report its descendants. |
| Logical size shown as reclaimable space | Report **estimated on-disk size**, not guaranteed reclaimed space. Include hidden files, use allocated-size metadata where available, and deduplicate hard links. Explain that APFS clones/shared extents can make estimates non-additive. |
| Version Shelf claims | Remove archive/restore actions from the MVP. Read-only reporting of older app copies/installers may be revisited later. Moving an app does not reclaim space and can break paths used by LaunchServices, Dock pins, or login items. |
| Missing developer artifacts | Add high-value detectors in stages. Docker and simulator data are report-only until each source has a safe, testable ownership boundary. Never run broad Docker prune commands. |
| Project-centric mental model | Group findings by project/repository where a project root is known; keep caches grouped by cache provider. Do not add a finding for both a project and one of its contained artifacts. |
| Weak test coverage | Make a real test target and behavior-focused tests a gate before expanding scope. Current `Tests/` source is not included in `Package.swift`, so it is not part of `swift test`. |
| GUI described as existing | Treat `concept/index.html` and `Sources/ProjectPurgeApp/main.swift` as design/prototype material only. `Package.swift` currently has no GUI target. Do not claim a shippable GUI until a target builds and is validated. |
| UUID selection identity and scan reset | Use stable finding identity derived from canonical path and filesystem identity. Preserve user selection across rescans only when the finding identity is unchanged. |
| Dead category / swallowed errors | Remove unused categories or produce them intentionally. Surface scan and archive-manifest errors; corrupt data must be recoverable and visible, not silently omitted. |

### Accuracy notes

- `project-purge --clean` currently moves every finding classified `Safe` to
  Trash without a dry-run confirmation. It is not safe to release.
- `--archive` and `--restore` currently move paths; they do not compress or
  verify a copy. Do not call this space recovery.
- The SwiftUI source is not a SwiftPM product/target. The concept is not the
  application.

## MVP scope

### In scope

1. **Read-only scan** of roots the user explicitly selects or configures.
   Never recursively scan all of the home directory by default.
2. **Evidence-bearing findings:** canonical path, artifact kind, project/cache
   owner where known, estimated allocated size, and scan limitations/warnings.
3. **Bounded traversal:** configurable depth/work limits, symlink avoidance,
   cancellation, progress, and explicit unreadable-root reporting.
4. **No overlapping totals:** a selected outer artifact owns its descendants.
5. **Text and JSON reports** with stable identities and warnings suitable for
   later automation.
6. **Useful developer detectors**, added incrementally:
   - Project-local `node_modules`, `Pods`, `target`, `build`, `.next`, and `dist`
   - Xcode DerivedData, CoreSimulator devices, iOS DeviceSupport, and
     `.xcarchive`
   - npm, pnpm, Yarn, Cargo, Swift Package Manager, Gradle, and Maven caches
   - Old app/installer versions as informational findings only, if version
     detection is reliable
7. **Project grouping** for findings beneath a detected repository root.

### Out of scope for this MVP

- Moving to Trash, permanent deletion, or cleanup scheduling
- `VersionShelf.archive` and `VersionShelf.restore`
- Docker cleanup or any command that changes Docker state
- Full-disk crawl, Spotlight/FSEvents indexing, and background monitoring
- A released GUI, installer, or App Store build
- “Safe to delete” labels or guaranteed reclaimed-space claims

## Architecture

Keep the layers separate:

1. **Scan (read-only):** enumerate configured roots and emit immutable findings
   plus warnings. Scanning must never mutate files.
2. **Plan (future, dry-run):** accept explicitly selected finding identities,
   re-scan and show exactly what an operation would affect. This stage does not
   mutate files.
3. **Execute (future, separately approved):** revalidate identity and contents
   immediately before the operation, use macOS Trash, report every success and
   failure, and support recovery. Never infer consent from a “Safe” category.

Core owns the data model and scanner. CLI and any future GUI call Core; UI code
does not implement filesystem decisions.

### Finding model requirements

- Stable identity includes canonical path and filesystem object identity
  (device + file number/inode and creation metadata where available).
- Size is an estimate based on allocated-size metadata where supported.
- Hard links are counted once. Hidden files are included.
- APFS clone/shared-extent effects are disclosed as an estimate limitation.
- Each finding states why it was detected and what was or was not inspected.
- Scan errors are first-class warnings tied to a root/path; they are not empty
  success results.

## Implementation batches

Implement one batch at a time. Do not silently continue into a later batch.

### Batch 0 — Make the current product honest and non-destructive

- Remove or hard-disable CLI `--clean`, `--archive`, and `--restore`.
- Change README positioning to a read-only reporter; remove cleanup claims.
- Remove “Safe” defaults and auto-selection from code paths that remain.
- Keep older-version information read-only or hide Version Shelf from the MVP.
- Make CLI errors explicit; do not serialize failures as empty/success output.
- Make `swift test` include an actual test target. If the local toolchain cannot
  run XCTest, document that environment limitation; do not claim tests passed.

**Acceptance:** no CLI command can move, trash, delete, archive, or restore a
user file. `--scan` and JSON output work; failures return a nonzero status and
explain the affected root.

### Batch 1 — Scan and measurement foundation

- Add configured roots and CLI root selection; use a small documented set of
  opt-in defaults, never the entire home folder.
- Add bounded traversal, progress, cancellation, symlink policy, and partial
  scan warnings.
- Implement stable identity, allocated-size estimate, hard-link deduplication,
  and strict nested-finding suppression.
- Keep detector rules independent from filesystem traversal and measurement.
- Add temporary-fixture tests for identity, permissions, hidden files, symlinks,
  nested matches, hard links, cancellation, and malformed/inaccessible roots.

**Acceptance:** deterministic scans over temporary fixtures; no overlapping
reported totals; every skipped root has an explicit reason.

### Batch 2 — Developer coverage and project grouping

- Add the detector families listed in MVP scope, with focused fixtures.
- Treat Docker data as read-only, isolated reporting; do not call prune/remove.
- Group project findings under repository roots without also counting the same
  bytes in a parent aggregate.
- Report estimates and detector evidence in both text and JSON.

**Acceptance:** each detector has positive and negative tests; project totals
do not double-count included artifacts.

### Batch 3 — Plan and execute (requires a separate safety review)

Do not begin this batch until scan/measurement gates pass and the user approves
cleanup behavior.

- Dry-run plan is the default and names exact paths and estimated sizes.
- Execution requires explicit identity selection and an explicit confirmation.
- Revalidate device/file identity and descendant inventory immediately before
  moving; abort if anything changed.
- Move to Trash only; never permanently unlink.
- Report partial failures without hiding them; test with temporary fixtures and
  injectable file-operation boundaries.
- Do not reintroduce a global “Safe” category. Any future suggestion must be
  evidence-backed, individually reviewable, and opt-in.

### Batch 4 — GUI (after Core is stable)

- Turn the HTML concept into a real UI only after the Core/reporting API is
  stable.
- Make partial-scan warnings and estimates visible, and keep the action flow
  disabled until Batch 3 passes review.
- Build and validate an actual app target before describing the GUI as
  available.

## Release gates

No destructive release until all are true:

- The test target is included and runs in supported CI/toolchains.
- Tests cover stale identity, changed descendants, nested artifacts,
  symlinks, hidden files, hard links, archive corruption (if archives return),
  and operation failure/rollback.
- CLI defaults to report/dry-run and destructive consent is explicit.
- Permission gaps and partial scans are visible in text, JSON, and UI.
- Size/reclaim copy says **estimated**, never guaranteed.
- A read-only independent review finds no path-only destructive operation.

## Handoff rule

When asking another agent to implement this document, assign **one numbered
batch** and its acceptance criteria. Ask for changed-file summary, tests run,
unverified behavior, and deviations. Review the diff against the relevant
acceptance gate before authorizing the next batch.
