import Foundation
import XCTest
@testable import ProjectPurgeCore
@testable import ProjectPurgeApp

final class JournalTests: XCTestCase {
    func testPartialScansNeverProduceDeltas() {
        func sample(_ days: Int, partial: Bool = false, root: String = "a") -> Snapshot {
            Snapshot(date: Date(timeIntervalSince1970: Double(days) * 86400),
                     roots: [root], sizes: [root: 20], partial: partial)
        }
        var history = Journal(scans: [sample(31), sample(29, partial: true), sample(21, root: "b"), sample(20), sample(1)])
        XCTAssertEqual(history.baseline(days: 0)?.date, sample(20).date)
        XCTAssertEqual(history.baseline(days: 7)?.date, sample(20).date)
        XCTAssertEqual(history.baseline(days: 30)?.date, sample(1).date)
        history.scans.insert(sample(32, partial: true), at: 0)
        XCTAssertNil(history.baseline(days: 0))
    }

    func testConcurrentChangesSurviveReloadAndClear() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("history.plist")
        let protected = dir.appendingPathComponent("protected.json")
        DispatchQueue.concurrentPerform(iterations: 12) { number in
            do {
                _ = try Protection.set("/project-\(number)", protected: true, at: protected)
                _ = try Journal.update(at: file) { journal in
                    let result = CleanupResult(schemaVersion: 1, results: [], cancelled: false)
                    let plan = CleanupPlan(schemaVersion: 1, items: [], issues: [], cancelled: false)
                    journal.append(CleanupEvent(result: result, plan: plan))
                }
            } catch { XCTFail(error.localizedDescription) }
        }
        XCTAssertEqual(try Journal.load(at: file).events.count, 12)
        XCTAssertEqual(try Protection.set("/project-3", protected: false, at: protected).count, 11)
        _ = try Journal.update(at: file) { $0 = Journal() }
        XCTAssertTrue(try Journal.load(at: file).events.isEmpty)
        XCTAssertEqual(try Protection.paths(at: protected).count, 11)
        try Data("corrupt".utf8).write(to: protected)
        XCTAssertThrowsError(try Protection.set("/another", protected: true, at: protected))
        XCTAssertEqual(try Data(contentsOf: protected), Data("corrupt".utf8))
    }

    func testActivityChangeRequiresAnotherReview() {
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/demo/node_modules"),
            name: "node_modules", path: "/demo/node_modules", category: .buildFolder,
            estimatedAllocatedBytes: 1, detail: "")
        let current = Activity.assess([item], blocked: [:], cancelled: CancellationFlag(), paths: ["/demo"])
        XCTAssertEqual(current.changes(in: [item], acknowledged: [], unknown: false).count, 1)
        XCTAssertTrue(current.changes(in: [item], acknowledged: [item.id], unknown: false).isEmpty)
        let unavailable = Activity(unknown: true)
        XCTAssertEqual(unavailable.changes(in: [item], acknowledged: [], unknown: false).count, 1)
    }
}
