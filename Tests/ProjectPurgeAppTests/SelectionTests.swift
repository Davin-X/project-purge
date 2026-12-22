import XCTest
import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class SelectionTests: XCTestCase {
    /// The ring must not promise space from another disk.
    func testHomeDiskCheck() {
        XCTAssertTrue(AppModel.isOnHomeDisk(NSHomeDirectory()))
        XCTAssertFalse(AppModel.isOnHomeDisk("/dev"))  // its own filesystem
        XCTAssertFalse(AppModel.isOnHomeDisk("/no/such/path"))
    }

    func testReportSaysHowMuchMoved() {
        func result(_ path: String, _ outcome: CleanupOutcome) -> CleanupResultItem {
            CleanupResultItem(path: path, category: .buildFolder, outcome: outcome,
                              message: "x", trashedPath: nil)
        }
        let report = AppModel.report(
            CleanupResult(schemaVersion: 1, results: [result("/a", .moved), result("/b", .failed)], issues: [], cancelled: false),
            bytes: ["/a": 2_000_000, "/b": 9_000_000])
        XCTAssertTrue(report.contains("Moved 1 item (about 2 MB)"), report)  // failed bytes not counted
        let none = AppModel.report(
            CleanupResult(schemaVersion: 1, results: [result("/b", .failed)], issues: [], cancelled: false), bytes: [:])
        XCTAssertTrue(none.hasPrefix("Nothing was moved."), none)
    }

    /// Fails if core rewords a message and raw command-line text reaches the app again.
    func testScanNotesArePlain() {
        for message in ["Root is a symlink; pass its target with --root to scan it.",
                        "No scan roots exist. Pass --root PATH to scan a directory.",
                        "Root is inside another scan root; skipped to avoid double counting.",
                        "Could not read directory: RAW", "Could not read file metadata.",
                        "Could not enumerate directory.", "Project folder does not exist."] {
            let note = AppModel.plainNote(ScanIssue(path: "/p", message: message))
            XCTAssertFalse(note.contains(message) || note.contains("--root") || note.contains("RAW"), note)
        }
    }

    func testTotalsAreMarkedOnlyWhenSomethingWasSkipped() {
        let model = AppModel(autoScan: false)
        XCTAssertFalse(model.totalsMayBeLow)
        model.issues = [ScanIssue(path: "/p", message: "Could not read directory: x")]
        XCTAssertTrue(model.totalsMayBeLow)
        model.issues = []
        model.limitsHit = ["Maximum entries 1 reached."]
        XCTAssertTrue(model.totalsMayBeLow)
        model.limitsHit = []
        model.wasCancelled = true
        XCTAssertTrue(model.totalsMayBeLow)
    }

    func testSelectAllTakesOnlyShownMovableItems() {
        func item(_ path: String, _ category: PurgeCategory) -> PurgeItem {
            PurgeItem(identity: FindingIdentity(canonicalPath: path), name: path, path: path,
                      category: category, estimatedAllocatedBytes: 1, detail: "")
        }
        let model = AppModel(autoScan: false)
        let shown = item("/p/a", .buildFolder), locked = item("/p/b", .buildFolder)
        let hidden = item("/p/c", .packageCache)
        model.items = [shown, locked, hidden]
        model.moveableIDs = [shown.id, hidden.id]
        model.category = .buildFolder
        XCTAssertEqual(model.selectableIDs, [shown.id])
        let all = model.visibleGroups.reduce(into: Set<FindingIdentity>()) { $0.formUnion(model.selectableIDs(in: $1)) }
        XCTAssertEqual(all, [shown.id])
    }

    func testOnlyKnownCacheLocationsGroupAsGlobal() {
        func item(_ path: String) -> PurgeItem {
            PurgeItem(identity: FindingIdentity(canonicalPath: path), name: (path as NSString).lastPathComponent,
                      path: path, category: .packageCache, estimatedAllocatedBytes: 1, detail: "")
        }
        let cache = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Developer/Xcode/DerivedData/App-abc"
        let model = AppModel(autoScan: false)
        model.items = [item(cache), item("/p/apps/web/node_modules")]
        let groups = Dictionary(uniqueKeysWithValues: model.visibleGroups.map { ($0.id, $0) })
        XCTAssertEqual(groups["global"]?.items.map(\.path), [cache])
        XCTAssertEqual(groups["/p/apps/web"]?.title, "web")
    }

    func testSortOrdersRowsAndKeepsGroupsBySize() {
        func item(_ path: String, _ bytes: UInt64, _ age: Double?) -> PurgeItem {
            PurgeItem(identity: FindingIdentity(canonicalPath: path), name: (path as NSString).lastPathComponent,
                      path: path, category: .buildFolder, estimatedAllocatedBytes: bytes, detail: "",
                      lastModified: age.map { Date(timeIntervalSince1970: $0) })
        }
        let model = AppModel(autoScan: false)
        model.items = [item("/p/b", 5, 100), item("/p/a", 9, nil), item("/p/c", 1, 300), item("/q/x", 20, 1)]
        func names() -> [String] { model.visibleGroups.first { $0.id == "/p" }!.items.map(\.name) }
        XCTAssertEqual(names(), ["a", "b", "c"])  // default: size, biggest first
        model.sort(by: .name)
        XCTAssertEqual(names(), ["a", "b", "c"])
        model.sort(by: .name)
        XCTAssertEqual(names(), ["c", "b", "a"])
        model.sort(by: .modified)
        XCTAssertEqual(names(), ["c", "b", "a"])  // newest first, unknown date last
        model.sort(by: .modified)
        XCTAssertEqual(names(), ["b", "c", "a"])  // unknown date still last
        XCTAssertEqual(model.visibleGroups.map(\.id), ["/q", "/p"])  // groups stay by total
        XCTAssertEqual(Set(PurgeCategory.sidebarOrder.compactMap { $0 }), Set(PurgeCategory.allCases))
        XCTAssertEqual(PurgeCategory.sidebarOrder.count, PurgeCategory.allCases.count + 1)
    }

    func testReviewCommandQuotesPaths() {
        let worktree = PurgeItem(identity: FindingIdentity(canonicalPath: "/p/x"), name: "x",
                                 path: "/p/it's; rm -rf ~", category: .agentWorktree,
                                 estimatedAllocatedBytes: 1, detail: "")
        XCTAssertEqual(AppModel.reviewCommand(worktree),
                       "git -C '/p/it'\\''s; rm -rf ~' -c core.fsmonitor=false status --short --ignored")
    }

    func testCustomAge() {
        let model = AppModel(autoScan: false)
        model.ageFilter = .custom
        model.customAge = 2
        model.customAgeUnit = .years
        XCTAssertEqual(model.ageDays, 730)
        model.customAge = 0
        XCTAssertEqual(model.ageDays, 365)
        model.customAge = .max
        XCTAssertEqual(model.ageDays, 999 * 365)
        XCTAssertTrue(model.isFiltered)
        model.clearFilters()
        XCTAssertFalse(model.isFiltered)
    }

    /// A selected item that a filter hides could be trashed unnoticed.
    func testEveryFilterDeselectsHiddenItems() {
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/p/node_modules"),
                             name: "node_modules", path: "/p/node_modules", category: .buildFolder,
                             estimatedAllocatedBytes: 1, detail: "")  // no date, so any age limit hides it
        // The scan that init starts cannot overwrite `items` while this test holds the main actor.
        let model = AppModel(autoScan: false)
        model.items = [item]
        let hide: [(String, () -> Void)] = [
            ("category", { model.category = .packageCache }),
            ("search", { model.search = "no match" }),
            ("age", { model.ageFilter = .month1 }),
            ("custom age", { model.ageFilter = .custom }),
            ("review only", { model.moveFilter = .reviewOnly; model.moveableIDs = [item.id]; model.moveFilter = .reviewOnly }),
        ]
        for (filter, apply) in hide {
            model.category = nil
            model.search = ""
            model.ageFilter = .any
            model.moveFilter = .all
            model.selectedIDs = [item.id]
            apply()
            XCTAssertTrue(model.selectedIDs.isEmpty, "\(filter) filter kept a hidden item selected")
        }
    }
}

extension SelectionTests {
    func testRestoreRefusesConflictAndReplacedTrash() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        let trash = home.appendingPathComponent(".Trash/item")
        let destination = home.appendingPathComponent("item")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let record = TrashRecord(CleanupResultItem(path: destination.path, category: .buildFolder,
            outcome: .moved, message: "", trashedPath: trash.path), bytes: 100)
        XCTAssertTrue(record.available)
        try Data("keep".utf8).write(to: destination)
        XCTAssertThrowsError(try record.restore(home: home)) {
            XCTAssertTrue($0.localizedDescription.contains("already at"), $0.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: destination), Data("keep".utf8))
        try fm.removeItem(at: destination)
        try record.restore(home: home)
        XCTAssertFalse(record.available)
        XCTAssertTrue(fm.fileExists(atPath: destination.path))
        try fm.moveItem(at: destination, to: home.appendingPathComponent("other"))
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        XCTAssertThrowsError(try record.restore(home: home))
    }

    func testRecommendationsExcludeActiveAndUnknownProjects() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("package.json"))
        let path = root.appendingPathComponent("node_modules").path
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: path), name: "node_modules", path: path,
            category: .buildFolder, estimatedAllocatedBytes: 1, detail: "", lastModified: Date(timeIntervalSince1970: 0))
        func assessment(_ paths: [String]?) -> Activity {
            Activity.assess([item], blocked: [:], cancelled: CancellationFlag(), paths: paths)
        }
        XCTAssertTrue(assessment(nil).recommended.isEmpty)
        XCTAssertTrue(assessment([path]).active.contains(item.id))
        XCTAssertTrue(assessment([path]).recommended.isEmpty)
        XCTAssertTrue(assessment([]).recommended.contains(item.id))
        let model = AppModel(autoScan: false)
        model.items = [item]
        model.recommended = [item.id]
        model.moveableIDs = [item.id]
        model.moveFilter = .recommended
        XCTAssertEqual(model.selectableIDs, [item.id])
        model.selectedIDs = [item.id]
        model.moveFilter = .selected
        XCTAssertEqual(model.visibleGroups.count, 1)
        model.selectedIDs.removeAll()
        XCTAssertTrue(model.visibleGroups.isEmpty)
    }
}
