import Foundation
import XCTest
@testable import ProjectPurgeCore

final class VersionShelfTests: XCTestCase {
    func testOnlyOlderInstallersAreReported() throws {
        let downloads = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("project-purge-shelf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloads) }
        for name in ["Tool-1.2.dmg", "Tool-1.10.dmg", "invoice_2024_01.zip", "invoice_2024_02.zip"] {
            try Data("x".utf8).write(to: downloads.appendingPathComponent(name))
        }

        let result = VersionShelf.scan(applicationsRoots: [], downloadsRoot: downloads)
        XCTAssertEqual(result.candidates.map { URL(fileURLWithPath: $0.path).lastPathComponent },
                       ["Tool-1.2.dmg"])
        XCTAssertTrue(result.issues.isEmpty)
    }
}
