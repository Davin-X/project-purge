import SwiftUI
import XCTest
import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class ReleaseSmokeTests: XCTestCase {
    func testRealTrashAndRestore() throws {
        guard ProcessInfo.processInfo.environment["PURGE_SMOKE"] == "1" else {
            throw XCTSkip("Set PURGE_SMOKE=1 to exercise macOS Trash with a temporary fixture.")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("PurgeSmoke-" + UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("node_modules", isDirectory: true)
        let file = folder.appendingPathComponent("fixture.txt")
        let untouched = root.appendingPathComponent("package.json")
        let contents = Data(UUID().uuidString.utf8)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try contents.write(to: file)
        try Data("{}".utf8).write(to: untouched)
        let config = ScanConfiguration(roots: [root], rootsAreExplicit: true)
        let items = ProjectPurgeScanner.scan(config).items
        XCTAssertEqual(items.map(\.path), [folder.path])
        let plan = CleanupEngine.makePlan(selections: [folder.path], configuration: config, confirmed: items.map(\.id))
        let blocks = CleanupEngine.executionIssues(for: plan)
        guard blocks.isEmpty, plan.items.count == 1, plan.items.first?.item.path == folder.path else {
            return XCTFail("Fixture not eligible: \(blocks)")
        }
        let result = CleanupEngine.execute(plan: plan, configuration: config)
        guard result.moved == 1 else { return XCTFail("Trash failed: \(result)") }
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        XCTAssertEqual(try Data(contentsOf: untouched), Data("{}".utf8))
        let event = CleanupEvent(result: result, plan: plan)
        let history = root.appendingPathComponent("history.plist")
        _ = try Journal.update(at: history) { $0.append(event) }
        let saved = try XCTUnwrap(Journal.load(at: history).events.first?.records.first)
        XCTAssertTrue(saved.available)
        let trashed = try XCTUnwrap(saved.trash)
        XCTAssertEqual(trashed.inode, items.first?.identity.inode)
        try saved.restore()
        XCTAssertFalse(saved.available)
        XCTAssertEqual(try Data(contentsOf: file), contents)
        XCTAssertEqual(try Data(contentsOf: untouched), Data("{}".utf8))
        XCTAssertEqual(ProjectPurgeScanner.scan(config).items.first?.id, items.first?.id)
    }

    func testUpdateIndicatorLifecycle() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = UpdateMonitor(defaults: defaults, installed: "0.3.0") { installed in
            UpdateCheck.evaluate(Data(#"{"tag_name":"v0.4.0","draft":false,"prerelease":false}"#.utf8), installed: installed)
        }
        let host = NSHostingController(rootView: UpdateIndicator(updates: monitor))
        let window = NSWindow(contentViewController: host)
        defer { window.orderOut(nil) }
        window.setContentSize(CGSize(width: 232, height: 100))
        func assertVisible(_ expected: Bool, line: UInt = #line) {
            // Allow the mounted view to process published changes before measuring.
            let deadline = Date().addingTimeInterval(2)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                window.layoutIfNeeded()
                let size = host.sizeThatFits(in: CGSize(width: 232, height: 100))
                if (size.height > 0) == expected { return }
            } while Date() < deadline
            XCTFail("Expected update indicator visibility: \(expected)", line: line)
        }
        let now = Date()
        assertVisible(false)
        await monitor.checkIfDue(now: now)
        XCTAssertEqual(monitor.available, "0.4.0")
        assertVisible(true)
        monitor.remindLater(now: now)
        assertVisible(false)
        await monitor.checkIfDue(now: now.addingTimeInterval(86400))
        assertVisible(true)
        monitor.skip("0.4.0")
        assertVisible(false)
    }

    func testLiveReleaseMetadata() async throws {
        guard ProcessInfo.processInfo.environment["PURGE_SMOKE"] == "1" else {
            throw XCTSkip("Set PURGE_SMOKE=1 to contact GitHub's public release endpoint.")
        }
        let result = await UpdateCheck.fetch(installed: "0.0.0")
        guard case .available(let version) = result else { return XCTFail("GitHub check returned \(result)") }
        print("Live stable release: \(version)")
    }
}
