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

    private func setModificationDate(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: url.path
        )
    }

    func testDetectorMatchesEveryNamedRule() {
        let detector = DefaultDetector()
        for name in ["node_modules", "Pods", "target", "build", "dist",
                     ".next", ".turbo", ".parcel-cache", ".nuxt",
                     ".build", ".gradle", ".venv", "venv"] {
            XCTAssertEqual(detector.match(directoryName: name)?.category, .buildFolder, name)
        }
        XCTAssertEqual(detector.match(directoryName: "DerivedData")?.category, .xcodeCache)
        XCTAssertEqual(detector.match(directoryName: "MyApp.xcarchive")?.category, .xcodeArchive)
        for name in ["Sources", "Documents", "node_modules.bak", "builds", "MyApp.xcarchive.bak"] {
            XCTAssertNil(detector.match(directoryName: name), name)
        }
    }

    func testRootProvidersMapKnownPaths() {
        let home = URL(fileURLWithPath: "/Users/test")
        let cases: [(String, PurgeCategory)] = [
            ("Library/Developer/Xcode/DerivedData", .xcodeCache),
            ("Library/Developer/CoreSimulator/Devices", .simulatorData),
            ("Library/Developer/Xcode/iOS DeviceSupport", .deviceSupport),
            ("Library/Containers/com.docker.docker", .containerData),
            ("Library/Group Containers/group.com.docker", .containerData),
            ("Library/pnpm/store", .packageCache),
            ("Library/Caches/Yarn", .packageCache),
            ("Library/Caches/org.swift.swiftpm", .packageCache),
            (".yarn/berry/cache", .packageCache),
            (".npm", .packageCache),
            (".cache", .packageCache),
            (".cargo", .packageCache),
            (".gradle/caches", .packageCache),
            (".m2/repository", .packageCache),
            ("go/pkg/mod/cache", .packageCache),
            ("Library/Group Containers/HUAQ24HBR6.dev.orbstack", .containerData),
            (".colima", .containerData),
            (".lima", .containerData),
            ("Library/Developer/Xcode/watchOS DeviceSupport", .deviceSupport),
            ("Library/Developer/Xcode/tvOS DeviceSupport", .deviceSupport),
            ("Library/Developer/Xcode/visionOS DeviceSupport", .deviceSupport),
            (".android/avd", .simulatorData),
            ("Library/Android/sdk", .packageCache),
            ("Library/Caches/Homebrew", .packageCache),
            ("Library/Caches/CocoaPods", .packageCache),
            ("Library/Caches/pip", .packageCache),
            ("Library/Caches/go-build", .packageCache),
            ("Library/Caches/ms-playwright", .packageCache),
            (".bun/install/cache", .packageCache),
            (".gradle/wrapper/dists", .packageCache),
            (".pub-cache", .packageCache),
            (".rustup", .packageCache),
            (".nuget/packages", .packageCache),
            ("Library/Caches/Codex", .appCache),
            ("Library/Caches/com.openai.codex", .appCache),
            ("Library/Caches/com.anthropic.claudefordesktop", .appCache),
            ("Library/Caches/claude-cli-nodejs", .appCache),
            ("Library/Caches/ai.opencode.desktop", .appCache),
            ("Library/Logs", .appCache),
        ]
        // Every default root needs a provider, except the ones that are searched.
        for root in ScanConfiguration.defaultRoots(home: home)
            where !["Archives", "extensions"].contains(root.lastPathComponent) {
            XCTAssertNotNil(RootProviders.match(for: root), root.path)
        }
        // Toolchains are listed for review, never moved.
        for path in ["Library/Android/sdk", ".pub-cache", ".rustup", "Library/Logs"] {
            XCTAssertFalse(RootProviders.isMoveable(home.appendingPathComponent(path)), path)
        }
        for (path, category) in cases {
            XCTAssertEqual(
                RootProviders.match(for: home.appendingPathComponent(path))?.category,
                category, path
            )
        }
        XCTAssertNil(RootProviders.match(for: home.appendingPathComponent("code/myapp")))
    }

    func testDockerRootEvidenceIsFilesystemOnly() {
        let match = RootProviders.match(
            for: URL(fileURLWithPath: "/Users/test/Library/Containers/com.docker.docker")
        )
        XCTAssertEqual(match?.category, .containerData)
        XCTAssertEqual(match?.evidence, "Docker data")
    }

    func testDefaultRootsCoverDeveloperFamilies() {
        let home = URL(fileURLWithPath: "/Users/test")
        let paths = ScanConfiguration.defaultRoots(home: home).map(\.path)
        for suffix in ["Library/Developer/Xcode/DerivedData",
                       "Library/Developer/Xcode/Archives",
                       "Library/Developer/Xcode/iOS DeviceSupport",
                       "Library/Developer/CoreSimulator/Devices",
                       "Library/Containers/com.docker.docker",
                       "Library/Group Containers/group.com.docker",
                       "Library/pnpm/store",
                       "Library/Caches/Yarn",
                       "Library/Caches/org.swift.swiftpm",
                       ".yarn/berry/cache",
                       ".gradle/caches",
                       ".m2/repository"] {
            XCTAssertTrue(paths.contains { $0.hasSuffix(suffix) }, suffix)
        }
    }

    func testProjectGroupingAggregatesFindings() throws {
        try withTemporaryDirectory { root in
            let repo = root.appendingPathComponent("myapp")
            try FileManager.default.createDirectory(
                at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
            try writeFile(repo.appendingPathComponent("node_modules/a.bin"), bytes: 1_000)
            try writeFile(repo.appendingPathComponent("target/b.bin"), bytes: 2_000)

            let summary = ProjectPurgeScanner.scan(customRoots: [root])
            XCTAssertEqual(summary.items.count, 2)
            XCTAssertTrue(summary.items.allSatisfy { $0.project?.name == "myapp" })
            XCTAssertEqual(summary.groups.count, 1)
            XCTAssertEqual(summary.groups.first?.itemCount, 2)
            XCTAssertEqual(
                summary.groups.first?.estimatedAllocatedBytes,
                summary.items.reduce(0) { $0 + $1.estimatedAllocatedBytes }
            )
            XCTAssertFalse(summary.items.contains { $0.path == repo.path })
        }
    }

    func testAgeUsesNewestSourceFileAndIgnoresBuildFolders() throws {
        try withTemporaryDirectory { root in
            let project = root.appendingPathComponent("project")
            let source = project.appendingPathComponent("Sources/main.swift")
            let nodeFile = project.appendingPathComponent("node_modules/pkg/a.bin")
            let targetFile = project.appendingPathComponent("target/debug/b.o")
            try writeFile(source)
            try writeFile(nodeFile)
            try writeFile(targetFile)

            let sourceDate = Date(timeIntervalSince1970: 1_600_000_000)
            let buildDate = Date(timeIntervalSince1970: 1_700_000_000)
            try setModificationDate(source, sourceDate)
            try setModificationDate(nodeFile, buildDate)
            try setModificationDate(targetFile, buildDate)

            func ages() -> [String: Date] {
                let summary = ProjectPurgeScanner.scan(customRoots: [project])
                return Dictionary(uniqueKeysWithValues: summary.items.compactMap { item in
                    item.lastModified.map { (item.name, $0) }
                })
            }

            var result = ages()
            XCTAssertEqual(result["node_modules"]?.timeIntervalSince1970 ?? 0,
                           sourceDate.timeIntervalSince1970, accuracy: 1)
            XCTAssertEqual(result["target"]?.timeIntervalSince1970 ?? 0,
                           sourceDate.timeIntervalSince1970, accuracy: 1)

            // A rebuild must not make an old project look new.
            try setModificationDate(nodeFile, buildDate.addingTimeInterval(10_000))
            try setModificationDate(targetFile, buildDate.addingTimeInterval(10_000))
            result = ages()
            XCTAssertEqual(result["node_modules"]?.timeIntervalSince1970 ?? 0,
                           sourceDate.timeIntervalSince1970, accuracy: 1)

            // Editing a source file updates the age.
            let edited = Date(timeIntervalSince1970: 1_750_000_000)
            try setModificationDate(source, edited)
            result = ages()
            XCTAssertEqual(result["node_modules"]?.timeIntervalSince1970 ?? 0,
                           edited.timeIntervalSince1970, accuracy: 1)
            XCTAssertEqual(result["target"]?.timeIntervalSince1970 ?? 0,
                           edited.timeIntervalSince1970, accuracy: 1)
        }
    }

    func testPackageCacheAgeIsUnknown() throws {
        try withTemporaryDirectory { root in
            let npm = root.appendingPathComponent(".npm")
            try writeFile(npm.appendingPathComponent("pkg/cache.bin"))

            let summary = ProjectPurgeScanner.scan(customRoots: [npm])
            XCTAssertEqual(summary.items.count, 1)
            XCTAssertNil(summary.items.first?.lastModified)
            XCTAssertNil(summary.items.first?.ageDescription)
        }
    }

    func testNestedRepositoryOverridesOuterProject() throws {
        try withTemporaryDirectory { root in
            let outer = root.appendingPathComponent("outer")
            let inner = outer.appendingPathComponent("inner")
            try FileManager.default.createDirectory(
                at: outer.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: inner.appendingPathComponent(".git"), withIntermediateDirectories: true
            )
            try writeFile(inner.appendingPathComponent("node_modules/a.bin"))
            try writeFile(outer.appendingPathComponent("target/b.bin"))

            let summary = ProjectPurgeScanner.scan(customRoots: [outer])
            let byName = Dictionary(uniqueKeysWithValues: summary.items.map { ($0.name, $0) })
            XCTAssertEqual(byName["node_modules"]?.project?.name, "inner")
            XCTAssertEqual(byName["target"]?.project?.name, "outer")
            XCTAssertEqual(summary.groups.count, 2)
        }
    }

    func testArchivesAreReportedPerArchive() throws {
        try withTemporaryDirectory { root in
            let archives = root.appendingPathComponent("Archives")
            try writeFile(archives.appendingPathComponent("App 1.xcarchive/Info.plist"))
            try writeFile(archives.appendingPathComponent("App 2.xcarchive/Info.plist"))

            let summary = ProjectPurgeScanner.scan(customRoots: [archives])
            XCTAssertEqual(summary.items.map(\.name).sorted(), ["App 1.xcarchive", "App 2.xcarchive"])
            XCTAssertTrue(summary.items.allSatisfy { $0.category == .xcodeArchive })
        }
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

    func testMeasurementSplitsTheTotalByTopFolder() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent(".cache")
            try writeFile(cache.appendingPathComponent("uv/a/b.bin"), bytes: 100_000)
            try writeFile(cache.appendingPathComponent("uv/c.bin"), bytes: 100_000)
            try writeFile(cache.appendingPathComponent("torch/d.bin"), bytes: 8)
            var seen = Set<FileKey>()
            var issues: [ScanIssue] = []

            let measurement = MeasurementEngine.measure(cache, maxEntries: 100, seenHardLinks: &seen, issues: &issues)
            XCTAssertEqual(Set(measurement.contents.keys), ["uv", "torch"])
            XCTAssertGreaterThanOrEqual(measurement.contents["uv"] ?? 0, 200_000)
            XCTAssertEqual(measurement.contents.values.reduce(0, +), measurement.allocatedBytes)
        }
    }

    func testScanKeepsTheSplitOnlyForTheSharedCacheFolder() throws {
        try withTemporaryDirectory { root in
            let cache = root.appendingPathComponent(".cache"), npm = root.appendingPathComponent(".npm")
            try writeFile(cache.appendingPathComponent("uv/a.bin"))
            try writeFile(npm.appendingPathComponent("_cacache/b.bin"))

            let items = ProjectPurgeScanner.scan(customRoots: [cache, npm]).items
            XCTAssertEqual(items.count, 2)
            XCTAssertEqual(items.first { $0.path.hasSuffix("/.cache") }?.contents.map { Array($0.keys) }, ["uv"])
            XCTAssertNil(items.first { $0.path.hasSuffix("/.npm") }?.contents)
        }
    }

    func testProgressMovesWhileOneBigFolderIsMeasured() throws {
        final class Log: @unchecked Sendable { var steps: [ScanProgress] = [] }
        try withTemporaryDirectory { root in
            let npm = root.appendingPathComponent(".npm")
            for name in ["a", "b", "c", "d"] { try writeFile(npm.appendingPathComponent("\(name)/x.bin")) }

            let log = Log()
            let summary = ProjectPurgeScanner.scan(ScanConfiguration(
                roots: [npm], rootsAreExplicit: true,
                progress: { log.steps.append($0) },
                isCancelled: { usleep(60_000); return false }  // slower than the limit on how often progress is sent
            ))
            let inside = log.steps.filter { $0.currentPath.contains("/.npm/") }
            XCTAssertTrue(inside.count > 1)
            let counts = log.steps.map(\.directoriesVisited)
            XCTAssertEqual(counts, counts.sorted())
            XCTAssertTrue(counts.last! <= summary.scan.directoriesVisited)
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

    func testSymlinkedRootIsReportedNotSilentlyEmpty() throws {
        try withTemporaryDirectory { root in
            let real = root.appendingPathComponent("real")
            try writeFile(real.appendingPathComponent("target/a.o"))
            let link = root.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

            let summary = ProjectPurgeScanner.scan(customRoots: [link])
            XCTAssertTrue(summary.items.isEmpty)
            XCTAssertTrue(summary.issues.contains { $0.message.contains("symlink") })
        }
    }
}
