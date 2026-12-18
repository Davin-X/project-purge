import XCTest
import ProjectPurgeCore
@testable import ProjectPurgeApp

final class ShareCardTests: XCTestCase {
    func testOnlyMovedItemsCountAndZeroOffersNothing() {
        func item(_ path: String, _ outcome: CleanupOutcome) -> CleanupResultItem {
            CleanupResultItem(path: path, category: .buildFolder, outcome: outcome, message: "", trashedPath: nil)
        }
        func total(_ items: [CleanupResultItem], issues: [ScanIssue] = []) -> UInt64 {
            let result = CleanupResult(schemaVersion: 1, results: items, issues: issues, cancelled: false)
            return AppModel.movedBytes(result, bytes: ["/a": 2_000_000, "/b": 5_000_000])
        }
        XCTAssertEqual(total([item("/a", .moved), item("/b", .failed)]), 2_000_000)
        XCTAssertEqual(total([item("/a", .failed), item("/b", .failed)]), 0)
        XCTAssertEqual(total([item("/a", .moved)], issues: [ScanIssue(path: "/a", message: "blocked")]), 0)
    }
}
