import Foundation
import XCTest
@testable import ProjectPurgeCore
@testable import ProjectPurgeApp

final class AuditFixTests: XCTestCase {
    func testEveryEditorIsScannedByDefault() {
        let home = URL(fileURLWithPath: "/home/me", isDirectory: true)
        let roots = Set(ScanConfiguration.defaultRoots(home: home).map(\.path))
        for folder in [".vscode", ".vscode-insiders", ".cursor", ".windsurf"] {
            XCTAssertTrue(roots.contains("/home/me/\(folder)/extensions"), folder)
        }
    }

    func testClearReplacesADamagedHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.plist")
        try Data("damaged".utf8).write(to: file)
        XCTAssertThrowsError(try Journal.load(at: file))
        _ = try Journal.clear(at: file)
        XCTAssertTrue(try Journal.load(at: file).events.isEmpty)
    }

    func testOwnProcessesDoNotCountAsActivity() {
        let output = "p10\nfcwd\nn/work/app\np20\nfcwd\nn/work/other\n"
        XCTAssertEqual(Activity.directories(in: output, ignoring: [10]), ["/work/other"])
    }

    func testScansMissingTheSameFoldersCompare() {
        func scan(_ missed: [String]) -> Snapshot {
            Snapshot(date: Date(), roots: ["/a"], sizes: [:], partial: !missed.isEmpty,
                     missed: missed.isEmpty ? nil : missed)
        }
        XCTAssertNotNil(Journal(scans: [scan([]), scan([])]).baseline(days: 0))
        XCTAssertNotNil(Journal(scans: [scan(["/x"]), scan(["/x"])]).baseline(days: 0))
        XCTAssertNil(Journal(scans: [scan(["/x"]), scan(["/y"])]).baseline(days: 0))
    }
}
