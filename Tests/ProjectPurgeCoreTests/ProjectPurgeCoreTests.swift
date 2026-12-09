import Foundation
import XCTest
@testable import ProjectPurgeCore

final class ProjectPurgeCoreTests: XCTestCase {
    func testSummaryAccumulatesSizes() {
        let items = [
            PurgeItem(name: "node_modules", path: "/tmp/node_modules", category: .buildFolder,
                      sizeBytes: 1024, detail: "~/node_modules"),
            PurgeItem(name: "dist", path: "/tmp/dist", category: .buildFolder,
                      sizeBytes: 2048, detail: "~/dist"),
        ]
        let summary = PurgeScanSummary(items: items)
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

    func testJSONReportIsAnObjectWithItemsAndIssues() throws {
        let summary = PurgeScanSummary(
            items: [
                PurgeItem(name: "node_modules", path: "/tmp/node_modules",
                          category: .buildFolder, sizeBytes: 1024, detail: "~/node_modules")
            ],
            issues: [ScanIssue(path: "/tmp", message: "boom")]
        )
        let data = try JSONEncoder().encode(summary)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["items"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((object["issues"] as? [[String: Any]])?.count, 1)
    }
}
