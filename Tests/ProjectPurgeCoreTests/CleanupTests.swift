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

final class CleanupTests: XCTestCase {
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-clean-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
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
            try writeFile(target.appendingPathComponent("a.bin"))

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
            try writeFile(target.appendingPathComponent("a.bin"))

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
            try writeFile(target.appendingPathComponent("a.bin"))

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

    func testExecuteAbortsWhenIdentityChanged() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent("a.bin"))

            let plan = CleanupEngine.makePlan(
                selections: [target.path], configuration: configuration(root)
            )
            // Replace the planned object with a different one at the same path.
            try FileManager.default.moveItem(
                at: target, to: root.appendingPathComponent("target-old")
            )
            try writeFile(target.appendingPathComponent("a.bin"))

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
            try writeFile(target.appendingPathComponent("a.bin"))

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
            try writeFile(target.appendingPathComponent("a.bin"))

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
            try writeFile(root.appendingPathComponent("target/a.bin"))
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
            try writeFile(target.appendingPathComponent("a.bin"))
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
        }
    }
}
