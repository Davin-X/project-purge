import Foundation
import XCTest
@testable import ProjectPurgeCore

final class ProjectPurgeCoreTests: XCTestCase {
    private func item(_ path: String, _ size: UInt64,
                      category: PurgeCategory = .buildFolder) -> PurgeItem {
        PurgeItem(
            identity: FindingIdentity(canonicalPath: path),
            name: URL(fileURLWithPath: path).lastPathComponent,
            path: path,
            category: category,
            estimatedAllocatedBytes: size,
            fileCount: 1,
            evidence: "test",
            detail: path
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
