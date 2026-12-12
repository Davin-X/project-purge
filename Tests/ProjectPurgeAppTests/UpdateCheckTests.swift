import XCTest
@testable import ProjectPurgeApp

final class UpdateCheckTests: XCTestCase {
    func testComparesTheLatestReleaseWithTheInstalledVersion() {
        func check(_ tag: String, _ installed: String) -> UpdateCheck {
            UpdateCheck.evaluate(Data(#"{"tag_name":"\#(tag)"}"#.utf8), installed: installed)
        }
        XCTAssertEqual(check("v0.2.0", "0.1.0"), .available("0.2.0"))
        XCTAssertEqual(check("v0.10.0", "0.9.0"), .available("0.10.0"))
        XCTAssertEqual(check("v0.2.0", "0.2.0"), .current)
        XCTAssertEqual(check("v0.1.0", "0.2.0"), .current)
        XCTAssertEqual(UpdateCheck.evaluate(Data(#"{"message":"Not Found"}"#.utf8), installed: "0.1.0"), .failed)
    }
}

private actor Releases {
    var calls = 0
    func next() -> UpdateCheck {
        calls += 1
        return .available("0.\(calls + 3).0")
    }
}

@MainActor
final class UpdateMonitorTests: XCTestCase {
    func testDefaultDailyScheduleAndSkip() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let releases = Releases()
        func monitor() -> UpdateMonitor {
            UpdateMonitor(defaults: defaults, installed: "0.3.0") { _ in await releases.next() }
        }
        let now = Date()
        let first = monitor()
        XCTAssertTrue(first.automatic)
        await first.checkIfDue(now: now)
        XCTAssertEqual(first.available, "0.4.0")
        let reopened = monitor()
        await reopened.checkIfDue(now: now.addingTimeInterval(86399))
        XCTAssertEqual(reopened.available, "0.4.0")
        reopened.skip("0.4.0")
        XCTAssertNil(reopened.available)
        let later = monitor()
        await later.checkIfDue(now: now.addingTimeInterval(86400))
        XCTAssertEqual(later.available, "0.5.0")
        later.automatic = false
        XCTAssertNil(later.available)
        let disabled = monitor()
        XCTAssertFalse(disabled.automatic)
        await disabled.checkIfDue(now: now.addingTimeInterval(172800))
        let calls = await releases.calls
        XCTAssertEqual(calls, 2)
    }

    func testManualCheckAndLocalReminderWorkWithAutomaticChecksOff() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let releases = Releases()
        defaults.set(false, forKey: "automaticUpdates")
        let monitor = UpdateMonitor(defaults: defaults, installed: "0.3.0") { _ in await releases.next() }
        let now = Date()
        let manual = await monitor.check(now: now)
        XCTAssertEqual(manual, .available("0.4.0"))
        monitor.remindLater(now: now)
        await monitor.checkIfDue(now: now.addingTimeInterval(86399))
        XCTAssertNil(monitor.available)
        await monitor.checkIfDue(now: now.addingTimeInterval(86400))
        XCTAssertEqual(monitor.available, "0.4.0")
        let calls = await releases.calls
        XCTAssertEqual(calls, 1)
    }

    func testOfflineCheckRetainsNoticeAndInstalledUpdateHidesIt() async {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "automaticUpdates")
        defaults.set("0.4.0", forKey: "latestUpdate")
        let old = UpdateMonitor(defaults: defaults, installed: "0.3.0") { _ in .failed }
        await old.checkIfDue()
        XCTAssertEqual(old.available, "0.4.0")
        let updated = UpdateMonitor(defaults: defaults, installed: "0.4.0") { _ in .failed }
        await updated.checkIfDue()
        XCTAssertNil(updated.available)
    }

    func testIgnoresDraftsPrereleasesAndUnexpectedTags() {
        for response in [#"{"tag_name":"v1.0.0","draft":true}"#,
                         #"{"tag_name":"v1.0.0","prerelease":true}"#,
                         #"{"tag_name":"v1.0.0-beta"}"#, #"{"tag_name":"other"}"#] {
            XCTAssertEqual(UpdateCheck.evaluate(Data(response.utf8), installed: "0.3.0"), .failed)
        }
    }
}
