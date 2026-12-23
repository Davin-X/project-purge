import SwiftUI
import XCTest
@testable import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class OverviewTests: XCTestCase {
    private func item(_ name: String, _ category: PurgeCategory, _ bytes: UInt64) -> PurgeItem {
        PurgeItem(identity: FindingIdentity(canonicalPath: "/p/" + name), name: name, path: "/p/" + name,
                  category: category, estimatedAllocatedBytes: bytes, detail: "")
    }

    func testBlocksFoldSmallCategoriesIntoOther() {
        let parts = PurgeCategory.allCases.enumerated().map { (category: $1, bytes: UInt64(100 - $0)) }
        let blocks = StorageBlock.blocks(parts)
        XCTAssertEqual(blocks.count, 6)
        XCTAssertEqual(blocks.last!.title, "Other")
        XCTAssertEqual(blocks.reduce(0) { $0 + $1.bytes }, parts.reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(blocks.reduce(Set()) { $0.union($1.categories) }, Set(PurgeCategory.allCases))
        XCTAssertEqual(StorageBlock.blocks(Array(parts.prefix(6))).map(\.categories.count), [1, 1, 1, 1, 1, 1])
        XCTAssertEqual(StorageBlock.blocks([(category: .appCache, bytes: 0)]).count, 0)
        XCTAssertEqual(StorageBlock.blocks([(category: .appCache, bytes: 1000), (category: .xcodeCache, bytes: 1)]).map(\.title), ["App caches"])
    }

    func testTilesFillTheAreaInProportion() {
        let area = CGRect(x: 0, y: 0, width: 600, height: 200)
        let sizes: [UInt64] = [600, 200, 100, 60, 39, 1]
        let tiles = StorageBlock.tiles(sizes, in: area)
        for (tile, size) in zip(tiles, sizes) {
            XCTAssertLessThan(abs(tile.width * tile.height - CGFloat(size) * 120), 0.01)
            XCTAssertTrue(area.insetBy(dx: -0.01, dy: -0.01).contains(tile))
        }
        for (i, a) in tiles.enumerated() {
            for b in tiles[(i + 1)...] {
                let overlap = a.intersection(b)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.01)
            }
        }
        XCTAssertEqual(StorageBlock.tiles([], in: area), [])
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
        model.expandedCategories = [MoveFilter.movable.rawValue + PurgeCategory.buildFolder.rawValue]
        let screen = NSHostingController(rootView: Overview(model: model))
        XCTAssertLessThanOrEqual(screen.sizeThatFits(in: CGSize(width: 728, height: 600)).width, 728)
        XCTAssertLessThanOrEqual(screen.sizeThatFits(in: .zero).height, 500)
    }
}
