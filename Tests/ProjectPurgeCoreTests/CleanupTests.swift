import Foundation
import XCTest
@testable import ProjectPurgeCore

private struct FakeMoverError: LocalizedError {
    var errorDescription: String? { "fake mover failed" }
}

private final class RecordingMover: TrashMoving, @unchecked Sendable {
    var trashed: [URL] = []
    var error: Error?

    func trash(_ url: URL) throws -> URL? {
        if let error { throw error }
        trashed.append(url)
        return URL(fileURLWithPath: "/Trash").appendingPathComponent(url.lastPathComponent)
    }
}

private final class CancellingMover: TrashMoving, @unchecked Sendable {
    let flag: CancellationBox
    var count = 0

    init(flag: CancellationBox) { self.flag = flag }

    func trash(_ url: URL) throws -> URL? {
        count += 1
        flag.cancel()
        return nil
    }
}

private final class CancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Lets the execute loop enter, then cancels inside revalidation.
private final class CancellingAfterFirstCheck: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        return calls > 1
    }
}

/// Cancels exactly once, on the second check, then clears again.
private final class CancelOnceOnSecondCheck: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        return calls == 2
    }
}

final class CleanupTests: XCTestCase {
    private func git(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments)")
    }
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-clean-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // So that only the rule under test can make `target` or `dist` plan-only.
        try writeFile(root.appendingPathComponent("package.json"))
        try body(root)
    }

    private func writeFile(_ url: URL, bytes: Int = 16) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(repeating: 0x41, count: bytes).write(to: url)
    }

    private func configuration(_ root: URL) -> ScanConfiguration {
        ScanConfiguration(roots: [root], rootsAreExplicit: true)
    }

    func testPlanSelectsFindingWithoutMoving() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertEqual(plan.items.first?.item.category, .buildFolder)
            XCTAssertEqual(plan.items.first?.inventory.fileCount, 1)
            XCTAssertGreaterThan(plan.items.first?.inventory.estimatedAllocatedBytes ?? 0, 0)
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        }
    }

    func testUnreadableDefaultRootDoesNotBlockOtherCleanup() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("app/target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let locked = root.appendingPathComponent("locked")
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

            let roots = [root.appendingPathComponent("app"), locked]
            let plan = CleanupEngine.makePlan(
                selections: [target.path],
                configuration: ScanConfiguration(roots: roots, rootsAreExplicit: false)
            )
            XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")

            // A folder the user named themselves still blocks.
            let strict = CleanupEngine.makePlan(
                selections: [target.path],
                configuration: ScanConfiguration(roots: roots, rootsAreExplicit: true)
            )
            XCTAssertFalse(strict.issues.isEmpty)
        }
    }

    func testPlanRejectsUnknownPath() throws {
        try withTemporaryDirectory { root in
            let missing = root.appendingPathComponent("missing").path
            let plan = CleanupEngine.makePlan(
                selections: [missing], configuration: configuration(root)
            )
            XCTAssertTrue(plan.items.isEmpty)
            XCTAssertEqual(plan.issues.count, 1)
            XCTAssertTrue(plan.issues.first?.message.contains("not a current finding") ?? false)
        }
    }

    func testPlanRejectsDuplicateSelection() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path, target.path], configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertTrue(plan.issues.contains { $0.message.contains("more than once") })
        }
    }

    func testExecuteMovesSelectionThroughInjectedMover() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )

            XCTAssertEqual(result.results.map(\.outcome), [.moved])
            XCTAssertEqual(result.moved, 1)
            XCTAssertEqual(mover.trashed.count, 1)
            XCTAssertEqual(mover.trashed.first?.lastPathComponent, "target")
        }
    }

    func testExecuteRefusesPlanOnlyCategory() throws {
        try withTemporaryDirectory { root in
            let archive = root.appendingPathComponent("Archives/MyApp.xcarchive")
            try writeFile(archive.appendingPathComponent("Info.plist"))

            let plan = CleanupEngine.makePlan(
                selections: [archive.path], configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.first?.item.category, .xcodeArchive)
            XCTAssertFalse(CleanupEngine.executionIssues(for: plan).isEmpty)

            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertEqual(result.failures, 1)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testDerivedDataMovesOnlyWhileXcodeIsClosed() throws {
        try withTemporaryDirectory { root in
            let derived = root.appendingPathComponent("Library/Developer/Xcode/DerivedData")
            try writeFile(derived.appendingPathComponent("a.o"))
            let plan = CleanupEngine.makePlan(selections: [derived.path], configuration: configuration(derived))
            XCTAssertEqual(plan.items.first?.item.category, .xcodeCache)
            XCTAssertTrue(CleanupEngine.executionIssues(for: plan, xcodeRunning: { false }, home: root).isEmpty)
            XCTAssertFalse(CleanupEngine.executionIssues(for: plan, xcodeRunning: { true }, home: root).isEmpty)

            // Xcode opened after the plan was made: the last check before the move still refuses.
            // The same layout anywhere else is not Xcode's folder.
            XCTAssertFalse(CleanupEngine.executionIssues(
                for: plan, xcodeRunning: { false }, home: root.appendingPathComponent("someone")).isEmpty)

            let mover = RecordingMover()
            let blocked = CleanupEngine.execute(plan: plan, configuration: configuration(derived),
                                                mover: mover, xcodeRunning: { true }, home: root)
            XCTAssertEqual(blocked.failures, 1)
            XCTAssertTrue(mover.trashed.isEmpty)

            // Xcode opened while the folder was being measured.
            var checks = 0
            let late = CleanupEngine.execute(plan: plan, configuration: configuration(derived),
                                             mover: mover, xcodeRunning: { checks += 1; return checks > 1 }, home: root)
            XCTAssertEqual(late.failures, 1)
            XCTAssertTrue(mover.trashed.isEmpty)

            let moved = CleanupEngine.execute(plan: plan, configuration: configuration(derived),
                                              mover: mover, xcodeRunning: { false }, home: root)
            XCTAssertEqual(moved.moved, 1)
        }
    }

    func testReplacedFolderNeedsNewConfirmation() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let shown = ProjectPurgeScanner.scan(configuration(root)).items.map(\.identity)
            XCTAssertTrue(CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root), confirmed: shown).issues.isEmpty)

            try FileManager.default.moveItem(at: target, to: root.appendingPathComponent("target-old"))
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root), confirmed: shown)
            let mover = RecordingMover()
            _ = CleanupEngine.execute(plan: plan, configuration: configuration(root), mover: mover)
            XCTAssertFalse(plan.issues.isEmpty)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    private func makeCleanClone(at clone: URL, root: URL) throws {
        let source = root.appendingPathComponent("source-" + UUID().uuidString)
        try writeFile(source.appendingPathComponent("main.swift"))
        try git(["init", "-q"], in: source)
        try git(["add", "main.swift"], in: source)
        try git(["-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                 "commit", "--no-gpg-sign", "-qm", "fixture"], in: source)
        try git(["clone", "-q", "--no-hardlinks", source.path, clone.path], in: root)
    }

    func testBuildFolderHoldingARepositoryIsPlanOnly() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("package.json"))
            let checkout = root.appendingPathComponent("build/checkout")
            try writeFile(checkout.appendingPathComponent("main.swift"))
            try git(["init", "-q"], in: checkout)
            try git(["add", "main.swift"], in: checkout)
            // A worktree or submodule has a `.git` file instead of a folder.
            try writeFile(root.appendingPathComponent("dist/sub/.git"))
            // SwiftPM makes these clones again, so they do not hold the folder back.
            try writeFile(root.appendingPathComponent("Package.swift"))
            let dep = root.appendingPathComponent(".build/checkouts/dep")
            try makeCleanClone(at: dep, root: root)

            let items = ProjectPurgeScanner.scan(configuration(root)).items
            let movable = CleanupEngine.moveableIDs(items)
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items.filter { movable.contains($0.id) }.map { URL(fileURLWithPath: $0.path).lastPathComponent },
                           [".build"])
            try writeFile(dep.appendingPathComponent("local.swift"))
            let plan = CleanupEngine.makePlan(selections: [root.appendingPathComponent(".build").path],
                configuration: configuration(root))
            XCTAssertFalse(CleanupEngine.executionIssues(for: plan).isEmpty)
            let mover = RecordingMover()
            _ = CleanupEngine.execute(plan: plan, configuration: configuration(root), mover: mover)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testOnlyToolMadeClonesAreIgnored() throws {
        try withTemporaryDirectory { root in
            let pip = root.appendingPathComponent("Library/Caches/pip")
            try writeFile(pip.appendingPathComponent("src/work/.git/HEAD"))
            let brew = root.appendingPathComponent("Library/Caches/Homebrew")
            try makeCleanClone(at: brew.appendingPathComponent("tool--git"), root: root)
            let derived = root.appendingPathComponent("DerivedData")
            try makeCleanClone(at: derived.appendingPathComponent("App-x/SourcePackages/checkouts/dep"), root: root)

            var issues: [ScanIssue] = []
            var links = Set<FileKey>()
            let repositories = [pip, brew, derived].map {
                MeasurementEngine.measure($0, maxEntries: 1000, seenHardLinks: &links,
                                          issues: &issues).containsRepository
            }
            XCTAssertEqual(repositories, [true, false, false])
        }
    }

    func testExtensionTakenBackAfterPlanningIsNotMoved() throws {
        try withTemporaryDirectory { root in
            let extensions = root.appendingPathComponent(".vscode/extensions")
            let old = extensions.appendingPathComponent("a.old-1.0.0")
            try writeFile(old.appendingPathComponent("package.json"))
            let flag = extensions.appendingPathComponent(".obsolete")
            try Data(#"{"a.old-1.0.0":true}"#.utf8).write(to: flag)
            let plan = CleanupEngine.makePlan(selections: [old.path], configuration: configuration(root))
            XCTAssertTrue(CleanupEngine.executionIssues(for: plan).isEmpty)

            try Data("{}".utf8).write(to: flag)
            let mover = RecordingMover()
            let result = CleanupEngine.execute(plan: plan, configuration: configuration(root), mover: mover)
            XCTAssertEqual(result.failures, 1)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testOuterRootDoesNotHideNestedCaches() throws {
        try withTemporaryDirectory { root in
            // One cache the walk would prune, one it would pass through, one inside a matched name.
            let caches = ["Library/Caches/Homebrew", ".npm", ".gradle/caches"]
                .map { root.appendingPathComponent($0) }
            for cache in caches { try writeFile(cache.appendingPathComponent("a.bin")) }
            try writeFile(root.appendingPathComponent(".gradle/other.bin"))

            let summary = ProjectPurgeScanner.scan(customRoots: [root] + caches)
            XCTAssertEqual(summary.items.map(\.name).sorted(), [".npm", "Homebrew", "caches"])
            XCTAssertTrue(summary.issues.isEmpty, "\(summary.issues)")
        }
    }

    /// A big cache must not use up the limit of the locations after it.
    func testEntryLimitCountsPerLocation() throws {
        try withTemporaryDirectory { root in
            let caches = [".npm", "Library/Caches/Homebrew"].map { root.appendingPathComponent($0) }
            for cache in caches { try writeFile(cache.appendingPathComponent("a.bin")) }
            for name in ["b.bin", "c.bin"] { try writeFile(caches[0].appendingPathComponent(name)) }

            let summary = ProjectPurgeScanner.scan(
                ScanConfiguration(roots: caches, rootsAreExplicit: true, maxEntries: 2))
            XCTAssertFalse(summary.scan.limitsHit.isEmpty)
            XCTAssertTrue(summary.items.contains { $0.name == "Homebrew" && $0.containsProtection != true })
        }
    }

    /// Unpacked projects can bring a `.git/config` that names a program to run.
    func testSafetyChecksNeverRunRepositoryPrograms() throws {
        try withTemporaryDirectory { root in
            let ran = root.appendingPathComponent("ran")
            try writeFile(root.appendingPathComponent("package.json"))
            try writeFile(root.appendingPathComponent("node_modules/a"))
            try git(["init", "-q"], in: root)
            try git(["config", "core.fsmonitor", "touch '\(ran.path)'"], in: root)
            _ = CleanupEngine.moveBlocks(ProjectPurgeScanner.scan(configuration(root)).items)
            XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path))
        }
    }

    /// A clone's submodules and `core.worktree` must not lead git to other config.
    func testCloneChecksStayInsideTheClone() throws {
        for attack in ["redirect", "submodule", "symlink"] {
            try withTemporaryDirectory { root in
                let ran = root.appendingPathComponent("ran")
                let source = root.appendingPathComponent("source")
                let sub = source.appendingPathComponent("sub")
                try writeFile(sub.appendingPathComponent("f"))
                try Data("* filter=x\n".utf8).write(to: sub.appendingPathComponent(".gitattributes"))
                for repository in [sub, source] {
                    try git(["init", "-q"], in: repository)
                    try git(["add", "-A"], in: repository)
                    try git(["-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                             "commit", "--no-gpg-sign", "-qm", "fixture"], in: repository)
                }
                try writeFile(root.appendingPathComponent("Package.swift"))
                let dep = root.appendingPathComponent(".build/checkouts/dep")
                try git(["clone", "-q", "--no-hardlinks", source.path, dep.path], in: root)

                let other = root.appendingPathComponent("other")
                let target = attack == "redirect" ? other.appendingPathComponent("sub") : dep.appendingPathComponent("sub")
                if attack == "symlink" {
                    // Several links back to the clone: following them would never finish.
                    for name in ["s1", "s2", "s3"] {
                        try git(["update-index", "--add", "--cacheinfo",
                                 "160000," + String(repeating: "1", count: 40) + "," + name], in: dep)
                        try FileManager.default.createSymbolicLink(
                            atPath: dep.appendingPathComponent(name).path, withDestinationPath: ".")
                    }
                } else {
                    try git(["clone", "-q", "--no-hardlinks", sub.path, target.path], in: root)
                    try git(["config", "filter.x.clean", "touch '\(ran.path)'; cat"], in: target)
                    // Same content, new date: git has to run the filter to compare.
                    try FileManager.default.setAttributes([.modificationDate: Date.distantPast],
                                                          ofItemAtPath: target.appendingPathComponent("f").path)
                }
                if attack == "redirect" { try git(["config", "core.worktree", other.path], in: dep) }

                _ = CleanupEngine.moveBlocks(ProjectPurgeScanner.scan(configuration(root)).items)
                XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path), attack)
            }
        }
    }

    func testDependencyFolderWithoutManifestIsPlanOnly() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("lib/node_modules/a.js"))
            try writeFile(root.appendingPathComponent("ios/Pods/a.m"))
            let items = ProjectPurgeScanner.scan(configuration(root)).items
            XCTAssertEqual(items.count, 2)
            XCTAssertTrue(CleanupEngine.moveableIDs(items).isEmpty)
        }
    }

    /// A project's own folder that happens to be called DerivedData may hold real data.
    func testOtherDerivedDataFolderIsPlanOnly() throws {
        try withTemporaryDirectory { root in
            let derived = root.appendingPathComponent("study/DerivedData")
            try writeFile(derived.appendingPathComponent("results.csv"))
            let plan = CleanupEngine.makePlan(selections: [derived.path], configuration: configuration(root))
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertFalse(CleanupEngine.executionIssues(for: plan, xcodeRunning: { false }).isEmpty)
        }
    }

    /// Which of the new finding kinds may move.
    func testOnlyRebuildableProjectFoldersMove() throws {
        try withTemporaryDirectory { root in
            let movable = ["swift/.build", "py/.venv", "java/.gradle"]
            let reviewOnly = ["bare/.build", "loose/venv", "home/.gradle",
                              "repo/.claude/worktrees/feature-x"]
            for path in movable + reviewOnly {
                try writeFile(root.appendingPathComponent(path + "/a.bin"))
            }
            for path in ["py/.venv/pyvenv.cfg", "loose/venv/pyvenv.cfg",
                         "swift/Package.swift", "py/requirements.txt", "java/build.gradle",
                         // A folder merely named venv is not a finding.
                         "docs/venv/notes.txt",
                         // A worktree's build output is covered by the worktree itself.
                         "repo/.claude/worktrees/feature-x/node_modules/a.js"] {
                try writeFile(root.appendingPathComponent(path))
            }
            let items = ProjectPurgeScanner.scan(configuration(root)).items
            let blocks = CleanupEngine.moveBlocks(items)
            let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
            let found = Dictionary(uniqueKeysWithValues: items.map {
                (String($0.path.dropFirst(base.count)), blocks[$0.id] == nil)
            })
            XCTAssertEqual(found, Dictionary(uniqueKeysWithValues:
                movable.map { ($0, true) } + reviewOnly.map { ($0, false) }))
        }
    }

    func testHomeFolderIsNotAProject() throws {
        try withTemporaryDirectory { home in
            try writeFile(home.appendingPathComponent("settings.gradle"))
            try writeFile(home.appendingPathComponent("app/settings.gradle"))
            XCTAssertTrue(ProjectMarkers.isMissing(for: home.path + "/.gradle", home: home))
            XCTAssertFalse(ProjectMarkers.isMissing(for: home.path + "/app/.gradle", home: home))
        }
    }

    /// Only the versions the editor marked are listed; nothing else inside
    /// `extensions`, and nothing the file points at outside it.
    func testOnlyObsoleteExtensionsAreFound() throws {
        for editor in [".vscode", ".vscode-insiders", ".cursor", ".windsurf"] {
        try withTemporaryDirectory { root in
            let extensions = root.appendingPathComponent("\(editor)/extensions")
            for path in ["a.old-1.0.0/node_modules/x.js", "a.live-2.0.0/node_modules/x.js"] {
                try writeFile(extensions.appendingPathComponent(path))
            }
            try writeFile(root.appendingPathComponent("outside/keep.txt"))
            try writeFile(extensions.appendingPathComponent(".private/key"))
            try FileManager.default.createSymbolicLink(
                at: extensions.appendingPathComponent("linked-1.0.0"),
                withDestinationURL: root.appendingPathComponent("outside"))
            try Data("""
            {"a.old-1.0.0":true,"a.live-2.0.0":false,"../../outside":true,\
            "..":true,".":true,"":true,".private":true,"linked-1.0.0":true,"gone-1.0.0":true}
            """.utf8).write(to: extensions.appendingPathComponent(".obsolete"))

            // Same result whether the scan starts above the folder or at it.
            for start in [root, extensions] {
                let items = ProjectPurgeScanner.scan(configuration(start)).items
                    .filter { !$0.path.hasSuffix("/outside") }
                XCTAssertEqual(items.map(\.name), ["a.old-1.0.0"])
                XCTAssertEqual(items.first?.category, .oldExtension)
                XCTAssertTrue(CleanupEngine.moveBlocks(items).isEmpty)
            }
            let live = extensions.appendingPathComponent("a.live-2.0.0")
            try writeFile(live.appendingPathComponent("package.json"))
            let inside = ProjectPurgeScanner.scan(configuration(live)).items
            XCTAssertEqual(inside.count, 1)
            XCTAssertEqual(CleanupEngine.moveBlocks(inside).count, 1)
        }
        }
    }

    func testExecuteAbortsWhenIdentityChanged() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            // Replace the planned object with a different one at the same path.
            try FileManager.default.moveItem(
                at: target, to: root.appendingPathComponent("target-old")
            )
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertEqual(result.results.first?.outcome, .failed)
            XCTAssertTrue(result.results.first?.message.contains("identity changed") ?? false)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testExecuteAbortsWhenContentsChanged() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            try writeFile(target.appendingPathComponent("b.bin"))

            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertEqual(result.results.first?.outcome, .failed)
            XCTAssertTrue(result.results.first?.message.contains("Contents changed") ?? false)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testExecuteReportsMoverFailure() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            let mover = RecordingMover()
            mover.error = FakeMoverError()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertEqual(result.results.first?.outcome, .failed)
            XCTAssertTrue(result.results.first?.message.contains("fake mover failed") ?? false)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testCancellationStopsBeforeNextItem() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("package.json"))
            try writeFile(root.appendingPathComponent("target/.rustc_info.json"))
            try writeFile(root.appendingPathComponent("node_modules/b.bin"))

            let box = CancellationBox()
            let config = ScanConfiguration(
                roots: [root], rootsAreExplicit: true,
                isCancelled: { box.isCancelled }
            )
            let plan = CleanupEngine.makePlan(
                selections: [
                    root.appendingPathComponent("target").path,
                    root.appendingPathComponent("node_modules").path,
                ],
                configuration: config
            )
            XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")

            let mover = CancellingMover(flag: box)
            let result = CleanupEngine.execute(plan: plan, configuration: config, mover: mover)

            XCTAssertTrue(result.cancelled)
            XCTAssertEqual(mover.count, 1)
            XCTAssertEqual(result.results.count, 1)
        }
    }

    func testExecuteRefusesPlanWithIssues() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let plan = CleanupEngine.makePlan(
                selections: [target.path, root.appendingPathComponent("missing").path],
                configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertFalse(plan.issues.isEmpty)

            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertTrue(mover.trashed.isEmpty)
            XCTAssertEqual(result.failures, plan.items.count)
            XCTAssertEqual(result.issues, plan.issues)
            XCTAssertFalse(result.cancelled)
        }
    }

    func testPlanReportsScanIssuesAndCleanBlocks() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let missing = root.deletingLastPathComponent()
                .appendingPathComponent("missing-\(UUID().uuidString)")
            let config = ScanConfiguration(
                roots: [root, missing], rootsAreExplicit: true
            )

            let plan = CleanupEngine.makePlan(selections: [target.path], configuration: config)
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertTrue(plan.issues.contains { $0.message == "Root does not exist." })

            let mover = RecordingMover()
            let result = CleanupEngine.execute(plan: plan, configuration: config, mover: mover)
            XCTAssertTrue(mover.trashed.isEmpty)
            XCTAssertEqual(result.results.map(\.outcome), [.failed])
            XCTAssertFalse(result.issues.isEmpty)
        }
    }

    func testToolchainHomesArePlanOnly() throws {
        try withTemporaryDirectory { root in
            let homes = [
                root.appendingPathComponent(".cargo"),
                root.appendingPathComponent(".m2/repository"),
                root.appendingPathComponent(".cache"),
            ]
            for home in homes {
                try writeFile(home.appendingPathComponent("bin/tool"))
                try writeFile(home.appendingPathComponent("credentials.toml"))
                let config = configuration(home)
                let plan = CleanupEngine.makePlan(
                    selections: [home.path], configuration: config
                )
                XCTAssertEqual(plan.items.count, 1, home.path)
                XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")
                guard let item = plan.items.first?.item else {
                    return XCTFail("missing plan item for \(home.path)")
                }
                XCTAssertEqual(item.category, .packageCache)
                XCTAssertFalse(CleanupEngine.isMoveable(item), home.path)
                XCTAssertFalse(CleanupEngine.executionIssues(for: plan).isEmpty, home.path)

                let mover = RecordingMover()
                let result = CleanupEngine.execute(
                    plan: plan, configuration: config, mover: mover
                )
                XCTAssertTrue(mover.trashed.isEmpty, home.path)
                XCTAssertEqual(result.results.map(\.outcome), [.failed], home.path)
                XCTAssertTrue(FileManager.default.fileExists(atPath: home.path), home.path)
            }
        }
    }

    func testCancellationDuringRevalidationReportsCancelled() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.count, 1)

            let cancel = CancellingAfterFirstCheck()
            let executeConfig = ScanConfiguration(
                roots: [root], rootsAreExplicit: true,
                isCancelled: { cancel.isCancelled }
            )
            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: executeConfig, mover: mover
            )

            XCTAssertTrue(result.cancelled)
            XCTAssertTrue(result.results.isEmpty)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testCancelledRevalidationStopsEvenIfCancelClears() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            let cancel = CancelOnceOnSecondCheck()
            let config = ScanConfiguration(
                roots: [root], rootsAreExplicit: true, isCancelled: { cancel.isCancelled }
            )
            let mover = RecordingMover()
            let result = CleanupEngine.execute(plan: plan, configuration: config, mover: mover)
            XCTAssertTrue(result.cancelled)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testGitTrackedFolderIsPlanOnly() throws {
        try withTemporaryDirectory { root in
            try git(["init", "-q"], in: root)
            let dist = root.appendingPathComponent("dist")
            try writeFile(dist.appendingPathComponent("index.js"))
            try git(["add", "dist/index.js"], in: root)

            let plan = CleanupEngine.makePlan(
                selections: [dist.path], configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.count, 1)
            XCTAssertFalse(CleanupEngine.isMoveable(plan.items[0].item))
            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertTrue(mover.trashed.isEmpty)
            XCTAssertEqual(result.results.map(\.outcome), [.failed])
        }
    }

    func testArtifactNamedFolderThatIsAGitRepoIsPlanOnly() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("repo/package.json"))
            let repo = root.appendingPathComponent("repo/dist")
            try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
            try git(["init", "-q"], in: repo)
            try writeFile(repo.appendingPathComponent("tracked.txt"))
            try git(["add", "tracked.txt"], in: repo)

            let plan = CleanupEngine.makePlan(
                selections: [repo.path], configuration: configuration(root)
            )
            XCTAssertEqual(plan.items.count, 1)
            // The scanner sees a build folder, not the repo inside it.
            XCTAssertNil(plan.items.first?.item.project)
            XCTAssertFalse(CleanupEngine.isMoveable(plan.items[0].item))
            XCTAssertFalse(CleanupEngine.executionIssues(for: plan).isEmpty)

            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertTrue(mover.trashed.isEmpty)
            XCTAssertEqual(result.results.map(\.outcome), [.failed])
        }
    }

    func testTrackedFolderIsPlanOnlyWhenScanRootIsInsideRepo() throws {
        try withTemporaryDirectory { root in
            try git(["init", "-q"], in: root)
            let sub = root.appendingPathComponent("packages/app")
            let dist = sub.appendingPathComponent("dist")
            let target = sub.appendingPathComponent("target")
            try writeFile(sub.appendingPathComponent("package.json"))
            try writeFile(dist.appendingPathComponent("index.js"))
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            try git(["add", "packages/app/dist/index.js"], in: root)

            let summary = ProjectPurgeScanner.scan(customRoots: [sub])
            XCTAssertEqual(summary.items.count, 2)
            let moveable = CleanupEngine.moveableIDs(summary.items)
            XCTAssertEqual(moveable, [summary.items.first { $0.name == "target" }!.id])
        }
    }

    func testDepthLimitDoesNotBlockPlan() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            try writeFile(root.appendingPathComponent("a/b/file"))
            let config = ScanConfiguration(roots: [root], rootsAreExplicit: true, maxDepth: 1)

            XCTAssertFalse(ProjectPurgeScanner.scan(config).scan.limitsHit.isEmpty)
            let plan = CleanupEngine.makePlan(selections: [target.path], configuration: config)
            XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")
            XCTAssertEqual(plan.items.count, 1)
        }
    }

    func testBuildFolderNeedsAProjectFileBesideIt() throws {
        try withTemporaryDirectory { root in
            let photos = root.appendingPathComponent("photos")
            try writeFile(photos.appendingPathComponent("build/a.jpg"))
            let item = try XCTUnwrap(ProjectPurgeScanner.scan(customRoots: [photos]).items.first)
            XCTAssertFalse(CleanupEngine.isMoveable(item))

            try writeFile(photos.appendingPathComponent("package.json"))
            XCTAssertFalse(CleanupEngine.isMoveable(item))
            try writeFile(photos.appendingPathComponent("build/CMakeCache.txt"))
            XCTAssertTrue(CleanupEngine.isMoveable(item))
        }
    }

    func testUntrackedBuildFolderInRepoIsMoveable() throws {
        try withTemporaryDirectory { root in
            try git(["init", "-q"], in: root)
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            XCTAssertNotNil(plan.items.first?.item.project)
            let mover = RecordingMover()
            let result = CleanupEngine.execute(
                plan: plan, configuration: configuration(root), mover: mover
            )
            XCTAssertEqual(result.results.map(\.outcome), [.moved])
        }
    }

    func testMoveableIDsBatchGitCheck() throws {
        try withTemporaryDirectory { root in
            try git(["init", "-q"], in: root)
            let tracked = root.appendingPathComponent("dist")
            let untracked = root.appendingPathComponent("target")
            try writeFile(tracked.appendingPathComponent("index.js"))
            try writeFile(untracked.appendingPathComponent(".rustc_info.json"))
            try git(["add", "dist/index.js"], in: root)

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.count, 2)
            let moveable = CleanupEngine.moveableIDs(summary.items)

            XCTAssertEqual(moveable.count, 1)
            XCTAssertTrue(moveable.contains(summary.items.first { $0.name == "target" }!.id))
            XCTAssertFalse(moveable.contains(summary.items.first { $0.name == "dist" }!.id))
        }
    }

    func testUnrelatedScanIssueDoesNotBlockPlan() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent(".rustc_info.json"))
            let locked = root.appendingPathComponent("locked")
            try writeFile(locked.appendingPathComponent("inner/x"))
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            }

            XCTAssertFalse(ProjectPurgeScanner.scan(customRoots: [root]).issues.isEmpty)
            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            XCTAssertTrue(plan.issues.isEmpty, "\(plan.issues)")
            XCTAssertEqual(plan.items.count, 1)
        }
    }
}

extension CleanupTests {
    func testNestedRepositoryBlocksCachesAndExtensions() throws {
        try withTemporaryDirectory { root in
            for name in ["Library/Caches/pip", "Library/Caches/Codex", "Library/Developer/Xcode/DerivedData"] {
                let folder = root.appendingPathComponent(name)
                try writeFile(folder.appendingPathComponent("project/.git/HEAD"))
                let plan = CleanupEngine.makePlan(selections: [folder.path], configuration: configuration(folder))
                XCTAssertTrue(try XCTUnwrap(plan.items.first).item.containsRepository)
                let mover = RecordingMover()
                let result = CleanupEngine.execute(plan: plan, configuration: configuration(folder),
                    mover: mover, xcodeRunning: { false }, home: root)
                XCTAssertEqual(result.failures, 1)
                XCTAssertTrue(mover.trashed.isEmpty)
            }
            let extensions = root.appendingPathComponent(".vscode/extensions")
            try writeFile(extensions.appendingPathComponent("demo-1.0.0/src/.git"))
            try Data(#"{"demo-1.0.0":true}"#.utf8).write(to: extensions.appendingPathComponent(".obsolete"))
            let old = try XCTUnwrap(ProjectPurgeScanner.scan(configuration(extensions)).items.first)
            XCTAssertFalse(CleanupEngine.isMoveable(old))
        }
    }

    func testProtectionAtAncestorAndInsideFinding() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("package.json"))
            let folder = root.appendingPathComponent("node_modules")
            try writeFile(folder.appendingPathComponent("lib/data"))
            let plan = CleanupEngine.makePlan(selections: [folder.path], configuration: configuration(root))
            XCTAssertTrue(CleanupEngine.executionIssues(for: plan).isEmpty)
            try writeFile(root.appendingPathComponent(".projectpurgeignore"))
            let mover = RecordingMover()
            _ = CleanupEngine.execute(plan: plan, configuration: configuration(root), mover: mover)
            XCTAssertTrue(mover.trashed.isEmpty)
            try FileManager.default.removeItem(at: root.appendingPathComponent(".projectpurgeignore"))
            try writeFile(folder.appendingPathComponent("lib/.projectpurgeignore"))
            let item = try XCTUnwrap(ProjectPurgeScanner.scan(configuration(root)).items.first)
            XCTAssertFalse(CleanupEngine.isMoveable(item))
            XCTAssertTrue(Protection.blocks(folder.path, paths: [folder.path + "/lib"]))
            XCTAssertFalse(Protection.blocks(folder.path, paths: [folder.path + "-old"]))
        }
    }

    func testSameSizeReplacementDoesNotMove() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("package.json"))
            let folder = root.appendingPathComponent("node_modules")
            let file = folder.appendingPathComponent("data")
            try writeFile(file)
            let plan = CleanupEngine.makePlan(selections: [folder.path], configuration: configuration(root))
            try Data(repeating: 0x42, count: 16).write(to: file, options: .atomic)
            let mover = RecordingMover()
            let result = CleanupEngine.execute(plan: plan, configuration: configuration(root), mover: mover)
            XCTAssertEqual(result.failures, 1)
            XCTAssertTrue(mover.trashed.isEmpty)
        }
    }

    func testCancelledSafetyChecksNeverEnableUncheckedRows() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("package.json"))
            try writeFile(root.appendingPathComponent("dist/notes.md"))
            try writeFile(root.appendingPathComponent("node_modules/a"))
            let items = ProjectPurgeScanner.scan(configuration(root)).items
            XCTAssertEqual(CleanupEngine.moveBlocks(items, isCancelled: { true }).count, 2)
            XCTAssertEqual(items.filter(CleanupEngine.isMoveable).map(\.name), ["node_modules"])
        }
    }

    func testProjectRefreshReusesOnlyGlobalMeasurements() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent(".npm")
            try writeFile(cache.appendingPathComponent("data"))
            try writeFile(root.appendingPathComponent("node_modules/data"))
            let config = ScanConfiguration(roots: [root, cache], rootsAreExplicit: false)
            let first = ProjectPurgeScanner.scan(config)
            try writeFile(cache.appendingPathComponent("new"))
            try writeFile(root.appendingPathComponent("node_modules/new"))
            let refresh = ProjectPurgeScanner.refreshProjects(config, previous: first.items)
            XCTAssertEqual(refresh.items.first { $0.name == ".npm" }?.fileCount, 1)
            XCTAssertEqual(refresh.items.first { $0.name == "node_modules" }?.fileCount, 2)
            let plan = CleanupEngine.makePlan(selections: [cache.path], configuration: config)
            XCTAssertEqual(plan.items.first?.inventory.fileCount, 2)
        }
    }
}
