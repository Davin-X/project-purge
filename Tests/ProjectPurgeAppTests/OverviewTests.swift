import SwiftUI
import XCTest
@testable import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class OverviewTests: XCTestCase {
    private func item(_ name: String, _ category: PurgeCategory, _ bytes: UInt64) -> PurgeItem {
        PurgeItem(identity: FindingIdentity(canonicalPath: "/p/" + name), name: (name as NSString).lastPathComponent, path: "/p/" + name,
                  category: category, estimatedAllocatedBytes: bytes, detail: "")
    }

    func testTitlesNameTheProjectOnlyForBuildFolders() {
        XCTAssertEqual(Overview.title(item("web/node_modules", .buildFolder, 1)), "web/node_modules")
        XCTAssertEqual(Overview.title(item("web/Cache", .appCache, 1)), "Cache")
    }

    func testCleanableCountsOnlyMovableItemsAndOnlyTheHomeDiskForFreeSpace() {
        let model = AppModel(autoScan: false, folders: [])
        let a = item("a", .buildFolder, 4), b = item("b", .appCache, 2), c = item("c", .xcodeCache, 1)
        model.items = [a, b, c]
        model.moveableIDs = [a.id, b.id]
        model.homeDiskIDs = [b.id, c.id]
        XCTAssertEqual(AppModel.bytes(model.cleanable), 6)
        XCTAssertEqual(model.cleanableHomeBytes, 2)
    }

    func testRowOpensOnlyItsItem() {
        let model = AppModel(autoScan: false, folders: [])
        let a = item("a/node_modules", .buildFolder, 3), b = item("b/node_modules", .buildFolder, 2)
        model.items = [a, b]
        model.showFinding(b)
        XCTAssertTrue(model.tool == nil)
        XCTAssertEqual(model.visibleItems.map(\.id), [b.id])

        let old = item("foo-1.2.1", .oldExtension, 1), newer = item("foo-1.2.10", .oldExtension, 1)
        model.items = [old, newer]
        model.showFinding(old)
        XCTAssertEqual(model.visibleItems.map(\.id), [old.id])
    }

    func testReviewOnlyFoldersSplitASharedCacheAndLeaveOutMovableItems() {
        let model = AppModel(autoScan: false, folders: [])
        let cache = PurgeItem(identity: FindingIdentity(canonicalPath: "/p/.cache"), name: ".cache", path: "/p/.cache", category: .packageCache,
                              estimatedAllocatedBytes: 9, detail: "~/.cache", contents: ["uv": 7, "mystery": 2, "empty": 0])
        let movable = item("a", .appCache, 50), devices = item("Devices", .simulatorData, 5)
        model.items = [movable, cache, devices]
        model.moveableIDs = [movable.id]
        XCTAssertEqual(model.reviewOnlyFolders.map(\.path), ["/p/.cache/uv", "/p/Devices", "/p/.cache/mystery"])
        XCTAssertEqual(model.reviewOnlyFolders.map(\.title), ["uv", "Devices", "mystery"])
        XCTAssertEqual(model.reviewOnlyFolders[2].note, "~/.cache")
        XCTAssertEqual(Overview.title(cache), "~/.cache")
    }

    func testReviewBlocksFillTheCardInProportion() {
        let frame = CGRect(x: 0, y: 0, width: 600, height: 200)
        let blocks = ReviewMap.blocks([50, 30, 20], in: frame)
        for (block, share) in zip(blocks, [0.5, 0.3, 0.2]) {
            XCTAssertTrue(abs(block.width * block.height / 120_000 - share) < 0.001)
            XCTAssertTrue(frame.insetBy(dx: -0.01, dy: -0.01).contains(block))
        }
        XCTAssertTrue(blocks[0].intersection(blocks[1]).width < 0.01 || blocks[0].intersection(blocks[1]).height < 0.01)
        // A tiny folder next to a huge one still gets a block that can be read and clicked.
        XCTAssertTrue(ReviewMap.blocks([1_000_000, 1], in: frame)[1].width > 40)
        XCTAssertEqual(ReviewMap.blocks([5], in: frame), [frame])
    }

    func testTinyChangesReadAsNoChange() {
        XCTAssertEqual(Overview.change(26_790_008_000, 26_790_000_000), "No change")
        XCTAssertEqual(Overview.change(1_000_000, 3_000_000), Trends.delta(1_000_000, 3_000_000))
    }

    func testDiskPartsNeverExceedTheDisk() {
        let parts = AppModel.diskParts((total: 100, free: 30), reclaimable: 90)
        XCTAssertEqual([parts.other, parts.reclaimable, parts.free], [0, 70, 30])
        let odd = AppModel.diskParts((total: 100, free: 130), reclaimable: 5)
        XCTAssertEqual([odd.other, odd.reclaimable, odd.free], [0, 0, 100])
    }

    func testReviewSelectsOnlyMovableRecommendationsAndNeverConfirms() {
        let model = AppModel(autoScan: false, folders: [])
        XCTAssertEqual(model.tool, .overview)
        let a = item("a", .buildFolder, 3), b = item("b", .buildFolder, 2), c = item("c", .appCache, 1)
        model.items = [a, b, c]
        model.moveableIDs = [a.id, c.id]
        model.recommended = [a.id, b.id]
        model.selectedIDs = [c.id]
        model.search = "c"
        XCTAssertTrue(model.tool == nil)
        model.open(.overview)
        model.reviewRecommended()
        XCTAssertTrue(model.tool == nil)
        XCTAssertEqual(model.selectedIDs, [a.id])
        XCTAssertFalse(model.confirmingTrash)
        model.showFindings(.buildFolder, .reviewOnly)
        XCTAssertEqual(model.visibleItems.map(\.id), [b.id])
        XCTAssertTrue(model.selectedIDs.isEmpty)
    }

    func testArrowKeysReachOverview() {
        let model = AppModel(autoScan: false, folders: [])
        model.moveSidebar(by: -1)
        XCTAssertEqual(model.tool, .overview)
        model.moveSidebar(by: 1)
        XCTAssertTrue(model.tool == nil && model.category == nil)
        model.moveSidebar(by: -1)
        XCTAssertEqual(model.tool, .overview)
    }

    func testOverviewWithResultsFitsTheSmallestWindow() {
        _ = NSApplication.shared
        let model = AppModel(autoScan: false, folders: ["/p"])
        model.items = PurgeCategory.allCases.map { item($0.rawValue, $0, 123_456_000_000) }
        model.moveableIDs = Set(model.items.prefix(6).map(\.id))
        model.recommended = model.moveableIDs
        model.disk = (2_000_000_000_000, 186_400_000_000)
        let screen = NSHostingController(rootView: Overview(model: model))
        XCTAssertLessThanOrEqual(screen.sizeThatFits(in: CGSize(width: 728, height: 600)).width, 728)
        XCTAssertLessThanOrEqual(screen.sizeThatFits(in: .zero).height, 500)
    }
}
