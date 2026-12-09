import Foundation
import XCTest
@testable import ProjectPurgeCore

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let stopAfter: Int

    init(stopAfter: Int) { self.stopAfter = stopAfter }

    func tick() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count > stopAfter
    }
}

final class ScanBehaviorTests: XCTestCase {
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-\(UUID().uuidString)", isDirectory: true)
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

    func testDetectorMatchesKnownNames() {
        let detector = DefaultDetector()
        XCTAssertEqual(detector.match(directoryName: "node_modules")?.category, .buildFolder)
        XCTAssertEqual(detector.match(directoryName: "DerivedData")?.category, .xcodeCache)
        XCTAssertEqual(detector.match(directoryName: ".next")?.category, .buildFolder)
        XCTAssertNil(detector.match(directoryName: "Sources"))
    }

    func testCacheProviderRootIsBucketFinding() throws {
        try withTemporaryDirectory { root in
            let npm = root.appendingPathComponent(".npm")
            try writeFile(npm.appendingPathComponent("pkg/cache.bin"))

            let summary = ProjectPurgeScanner.scan(customRoots: [npm])
            XCTAssertEqual(summary.items.count, 1)
            XCTAssertEqual(summary.items.first?.category, .packageCache)
            XCTAssertEqual(summary.items.first?.fileCount, 1)
            XCTAssertGreaterThan(summary.scan.directoriesVisited, 0)
            XCTAssertGreaterThan(summary.scan.entriesVisited, 0)
        }
    }

    func testNestedRootsAreScannedOnce() throws {
        try withTemporaryDirectory { root in
            let project = root.appendingPathComponent("project")
            try writeFile(project.appendingPathComponent("target/debug/build/out.o"))

            let summary = ProjectPurgeScanner.scan(customRoots: [project, project.appendingPathComponent("target")])
            XCTAssertEqual(summary.items.map(\.name), ["target"])
            XCTAssertEqual(summary.issues.count, 1)
            XCTAssertTrue(summary.issues.first?.message.contains("inside another scan root") ?? false)
        }
    }

    func testNoExistingDefaultRootsIsReported() {
        let missing = URL(fileURLWithPath: "/definitely/not/a/real/project-purge-root")
        let summary = ProjectPurgeScanner.scan(
            ScanConfiguration(roots: [missing], rootsAreExplicit: false)
        )
        XCTAssertTrue(summary.items.isEmpty)
        XCTAssertEqual(summary.issues.count, 1)
        XCTAssertTrue(summary.issues.first?.message.contains("No scan roots exist") ?? false)
    }

    func testNestedArtifactReportedOnlyAtTopLevel() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("project/target/debug/build/out.o"))

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.count, 1)
            XCTAssertEqual(summary.items.first?.name, "target")
            XCTAssertEqual(summary.items.first?.fileCount, 1)
        }
    }

    func testHiddenArtifactDirectoryIsDetected() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent(".next/app.js"))

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.map(\.name), [".next"])
        }
    }

    func testMaxDepthStopsTraversal() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("a/target/out.o"))

            let tooShallow = ProjectPurgeScanner.scan(
                ScanConfiguration(roots: [root], rootsAreExplicit: true, maxDepth: 1)
            )
            XCTAssertTrue(tooShallow.items.isEmpty)
            XCTAssertFalse(tooShallow.scan.limitsHit.isEmpty)

            let deepEnough = ProjectPurgeScanner.scan(
                ScanConfiguration(roots: [root], rootsAreExplicit: true, maxDepth: 2)
            )
            XCTAssertEqual(deepEnough.items.map(\.name), ["target"])
        }
    }

    func testDepthLimitIgnoresFilesAndPrunedDirectories() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("a/file.txt"))
            try writeFile(root.appendingPathComponent("a/.git/HEAD"))

            let summary = ProjectPurgeScanner.scan(
                ScanConfiguration(roots: [root], rootsAreExplicit: true, maxDepth: 1)
            )
            XCTAssertTrue(summary.scan.limitsHit.isEmpty)
            XCTAssertFalse(summary.scan.cancelled)
        }
    }

    func testMaxEntriesStopsTraversal() throws {
        try withTemporaryDirectory { root in
            for name in ["a", "b", "c"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(name), withIntermediateDirectories: true
                )
            }

            let config = ScanConfiguration(roots: [root], rootsAreExplicit: true, maxEntries: 1)
            let summary = ProjectPurgeScanner.scan(config)
            XCTAssertFalse(summary.scan.limitsHit.isEmpty)
        }
    }

    func testSymlinksAreNotFollowed() throws {
        try withTemporaryDirectory { root in
            let outside = root.appendingPathComponent("outside")
            try writeFile(outside.appendingPathComponent("target/out.o"))
            let project = root.appendingPathComponent("project")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: project.appendingPathComponent("linked"), withDestinationURL: outside
            )

            let summary = ProjectPurgeScanner.scan(customRoots: [project])
            XCTAssertTrue(summary.items.isEmpty)
        }
    }

    func testHiddenFilesAreIncludedInMeasurement() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("target/.hidden"))

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.count, 1)
            XCTAssertEqual(summary.items.first?.fileCount, 1)
        }
    }

    func testHardLinksCountOnce() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            let first = target.appendingPathComponent("a.bin")
            try writeFile(first)
            try FileManager.default.linkItem(
                at: first, to: target.appendingPathComponent("b.bin")
            )

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.first?.fileCount, 1)
        }
    }

    func testSymlinkInsideArtifactIsNotCounted() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("target")
            try writeFile(target.appendingPathComponent("a.bin"))
            let external = root.appendingPathComponent("outside.bin")
            try writeFile(external)
            try FileManager.default.createSymbolicLink(
                at: target.appendingPathComponent("link.bin"), withDestinationURL: external
            )

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.first?.fileCount, 1)
        }
    }

    func testCancellationStopsScanAndFlagsResult() throws {
        try withTemporaryDirectory { root in
            for name in ["a", "b", "c", "d"] {
                try FileManager.default.createDirectory(
                    at: root.appendingPathComponent(name), withIntermediateDirectories: true
                )
            }
            let counter = CallCounter(stopAfter: 1)
            let config = ScanConfiguration(
                roots: [root], rootsAreExplicit: true,
                isCancelled: { counter.tick() }
            )
            let summary = ProjectPurgeScanner.scan(config)
            XCTAssertTrue(summary.scan.cancelled)
        }
    }

    func testMeasurementStopsWhenCancelled() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("target/a.bin"))
            var seen = Set<FileKey>()
            var issues: [ScanIssue] = []

            let measurement = MeasurementEngine.measure(
                root.appendingPathComponent("target"), maxEntries: 100,
                seenHardLinks: &seen, issues: &issues, isCancelled: { true }
            )
            XCTAssertTrue(measurement.cancelled)
            XCTAssertEqual(measurement.fileCount, 0)
        }
    }

    func testFindingsAreOrderedBySizeThenPath() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("a/node_modules/big.bin"), bytes: 1_000_000)
            try writeFile(root.appendingPathComponent("b/dist/small.bin"), bytes: 16)

            let items = ProjectPurgeScanner.scan(customRoots: [root]).items
            XCTAssertEqual(items.map(\.name), ["node_modules", "dist"])
        }
    }

    func testIdentityIsStableAcrossScans() throws {
        try withTemporaryDirectory { root in
            try writeFile(root.appendingPathComponent("target/a.bin"))

            let first = ProjectPurgeScanner.scan(customRoots: [root]).items.first
            let second = ProjectPurgeScanner.scan(customRoots: [root]).items.first
            XCTAssertNotNil(first)
            XCTAssertEqual(first?.identity, second?.identity)
        }
    }
}
