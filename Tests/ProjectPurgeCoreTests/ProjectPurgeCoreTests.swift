import Foundation
import XCTest
@testable import ProjectPurgeCore

final class ProjectPurgeCoreTests: XCTestCase {
    private func item(_ path: String, _ size: UInt64,
                      category: PurgeCategory = .buildFolder,
                      lastModified: Date? = nil) -> PurgeItem {
        PurgeItem(
            identity: FindingIdentity(canonicalPath: path),
            name: URL(fileURLWithPath: path).lastPathComponent,
            path: path,
            category: category,
            estimatedAllocatedBytes: size,
            fileCount: 1,
            evidence: "test",
            detail: path,
            lastModified: lastModified
        )
    }

    func testSummaryAccumulatesSizes() {
        let summary = PurgeScanSummary(items: [
            item("/tmp/node_modules", 1024),
            item("/tmp/dist", 2048),
        ])
        XCTAssertEqual(summary.sizeBytes, 3072)
        XCTAssertTrue(summary.issues.isEmpty)
    }

    func testMissingCustomRootIsReportedAsIssue() {
        let root = URL(fileURLWithPath: "/definitely/not/a/real/project-purge-root")
        let summary = ProjectPurgeScanner.scan(customRoots: [root])
        XCTAssertTrue(summary.items.isEmpty)
        XCTAssertEqual(summary.issues.count, 1)
        XCTAssertEqual(summary.issues.first?.path, root.path)
        XCTAssertFalse(summary.issues.first?.message.isEmpty ?? true)
    }

    func testUnreadableCustomRootIsReportedAsIssue() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        try XCTSkipIf((try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil,
                      "Directory remained readable after chmod; likely running as root.")

        let summary = ProjectPurgeScanner.scan(customRoots: [root])
        XCTAssertTrue(summary.items.isEmpty)
        XCTAssertEqual(summary.issues.first?.path, root.path)
    }

    func testAgeFilterIncludesOldAndExcludesNewAndUnknown() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = item("/tmp/old", 1, lastModified: now.addingTimeInterval(-91 * 86_400))
        let edge = item("/tmp/edge", 1, lastModified: now.addingTimeInterval(-90 * 86_400))
        let new = item("/tmp/new", 1, lastModified: now.addingTimeInterval(-89 * 86_400))
        let unknown = item("/tmp/unknown", 1)

        XCTAssertTrue(old.isOlderThan(days: 90, now: now))
        XCTAssertTrue(edge.isOlderThan(days: 90, now: now))
        XCTAssertFalse(new.isOlderThan(days: 90, now: now))
        XCTAssertFalse(unknown.isOlderThan(days: 90, now: now))
    }

    func testJSONReportHasSchemaScanItemsAndIssues() throws {
        let summary = PurgeScanSummary(
            items: [item("/tmp/node_modules", 1024)],
            issues: [ScanIssue(path: "/tmp", message: "boom")],
            scan: ScanStats(roots: ["~/.npm"], directoriesVisited: 1, entriesVisited: 2,
                            cancelled: false, limitsHit: [], measurement: "allocated-estimate")
        )
        let data = try JSONEncoder().encode(summary)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["items"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((object["issues"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(object["schemaVersion"] as? Int, ProjectPurgeScanner.schemaVersion)
        XCTAssertTrue((object["groups"] as? [[String: Any]])?.isEmpty ?? false)
        let item = try XCTUnwrap((object["items"] as? [[String: Any]])?.first)
        XCTAssertNil(item["project"])
        let scan = try XCTUnwrap(object["scan"] as? [String: Any])
        XCTAssertEqual(scan["measurement"] as? String, "allocated-estimate")
    }
}
