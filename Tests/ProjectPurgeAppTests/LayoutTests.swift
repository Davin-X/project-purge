import SwiftUI
import XCTest
import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class LayoutTests: XCTestCase {
    func testSidebarToolsFollowCategoriesInTallWindow() throws {
        _ = NSApplication.shared
        let model = AppModel(autoScan: false)
        let root = SidebarView(model: model).frame(width: 248, height: 900)
            .background(Color.white).environment(\.colorScheme, .light)
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: 248, height: 900)
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Sample the text column. Tools should follow the categories,
        // leaving the extra space below the last tool.
        func ink(_ range: Range<Int>) -> Int {
            var count = 0
            for y in range {
                for x in stride(from: 44, to: 185, by: 2) {
                    let pixel = bitmap.colorAt(x: x * bitmap.pixelsWide / 248, y: y * bitmap.pixelsHigh / 900)
                    if let c = pixel?.usingColorSpace(.sRGB), c.redComponent < 0.75 { count += 1 }
                }
            }
            return count
        }
        XCTAssertGreaterThan(ink(540..<675), 25)
        XCTAssertLessThan(ink(852..<900), 10)
    }

    func testExtensionTitlePreservesVersionAndPath() {
        let name = "example.my-extension-2.1.345-darwin-arm64"
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/" + name), name: name,
            path: "/" + name, category: .oldExtension, estimatedAllocatedBytes: 42, detail: name)
        XCTAssertEqual(item.rowTitle, "example.my-extension  2.1.345")
        XCTAssertEqual(item.path, "/" + name)
    }

    func testControlsFitCompactAndWideWindowsWithCustomAgeAndSelection() {
        _ = NSApplication.shared
        let model = AppModel(autoScan: false)
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/project/node_modules"),
            name: "node_modules", path: "/project/node_modules", category: .buildFolder,
            estimatedAllocatedBytes: 20_000_000_000, detail: "", lastModified: .distantPast)
        model.items = [item]
        model.moveableIDs = [item.id]
        model.homeDiskIDs = [item.id]
        model.recommended = [item.id]
        model.selectedIDs = [item.id]
        model.ageFilter = .custom
        model.moveFilter = .recommended
        model.disk = (500_000_000_000, 100_000_000_000)

        for width in [720.0, 1220.0] {
            let proposal = CGSize(width: width, height: 400)
            let filter = NSHostingController(rootView: FilterBarView(model: model))
            let header = NSHostingController(rootView: HeaderView(model: model))
            XCTAssertLessThanOrEqual(filter.sizeThatFits(in: proposal).width, proposal.width)
            XCTAssertLessThanOrEqual(header.sizeThatFits(in: proposal).width, proposal.width)
        }
    }
}
