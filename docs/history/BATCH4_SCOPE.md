# Project Purge — Batch 4 Scope

**Status:** Implemented (Batch 4)
**Parent:** `docs/history/BUILD_DECISIONS.md` → Batch 4
**Prerequisite:** Batches 1–3 complete; Batch 3 passed review (`58556fa` + fixes `f4c9940`)

## Goal

Turn the SwiftUI prototype into a real, building app target that reports the
same evidence as the CLI: findings, detector evidence, estimated sizes, and
scan warnings. The GUI stays read-only; moving files remains the CLI's guarded
`--plan`/`--clean` flow.

## Changes

- `ProjectPurgeApp` is a SwiftPM executable product/target depending on
  `ProjectPurgeCore`; `Sources/ProjectPurgeApp/main.swift` renamed to
  `ProjectPurgeApp.swift`.
- Model now carries `issues`, `limitsHit`, and `wasCancelled` from the scan
  summary; a warnings strip shows them above the list.
- Sizes are labelled estimated everywhere (`Total (est.)`, `Selected (est.)`);
  "reclaimable"/"recoverable" copy removed.
- Rows show detector `evidence` and project name when present.
- Selection survives a rescan only for findings whose identity is unchanged
  (`formIntersection` with the new items' identities).
- No `@State`/`@StateObject`/`@EnvironmentObject`: the model is passed
  explicitly as `@ObservedObject`, so the target builds with Command Line
  Tools only (no Xcode/SwiftUIMacros plugin required).
- VS Code launch configs added for the app (debug/release).

## Out of scope

- GUI plan/clean actions, confirmation UI, archive/restore.
- Signed app bundle, notarization, App Store build.
- Scanning user-picked roots from the GUI (CLI `--root` covers this).

## Verification

- `swift build` (all products) and `swift build --product ProjectPurgeApp` pass.
- `swift test` could not run in this session: this machine has Command Line
  Tools only (no XCTest module) and the external Xcode volume is not mounted.
  Core/tests are unchanged by this batch; last green run was 40 tests at
  `f4c9940`.
- App launched briefly from `.build/debug/ProjectPurgeApp` to confirm it starts
  without crashing; no screenshot taken.
