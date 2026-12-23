import SwiftUI
import XCTest
import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class DemoScreenshots: XCTestCase {
    // Only export on request. All displayed paths and sizes are synthetic.
    func testExport() throws {
        guard let folder = ProcessInfo.processInfo.environment["PURGE_SCREENSHOTS"] else {
            throw XCTSkip("Set PURGE_SCREENSHOTS to export demo images")
        }
        _ = NSApplication.shared
        let model = AppModel(autoScan: false, folders: ["~/Projects"])
        let rows: [(String, String, PurgeCategory, Int, Int)] = [
            ("atlas-web", "node_modules", .buildFolder, 8450, 142),
            ("atlas-web", ".next", .buildFolder, 3240, 142),
            ("atlas-web", ".turbo", .buildFolder, 760, 142),
            ("orbit-ios", "Pods", .buildFolder, 4520, 98),
            ("orbit-ios", "build", .buildFolder, 2750, 98),
            ("studio", "node_modules", .buildFolder, 3890, 15),
            ("studio", "dist", .buildFolder, 820, 15),
            ("ledger", "target", .buildFolder, 2640, 35),
            ("ledger", ".venv", .buildFolder, 510, 35)
        ]
        model.items = rows.map { project, name, category, mb, days in
            let root = "/Users/demo/Projects/" + project
            let path = root + "/" + name
            return PurgeItem(identity: FindingIdentity(canonicalPath: path), name: name, path: path,
                category: category, estimatedAllocatedBytes: UInt64(mb) * 1_000_000,
                detail: "~/Projects/" + project + "/" + name,
                project: ProjectReference(name: project, root: root),
                lastModified: Date().addingTimeInterval(-Double(days) * 86400))
        }
        for (name, category, mb) in [("npm cache", PurgeCategory.packageCache, 3580),
                                     ("Xcode DerivedData", .xcodeCache, 3760),
                                     ("Simulator devices", .simulatorData, 2150)] {
            let path = "/Users/demo/Library/" + name
            model.items.append(PurgeItem(identity: FindingIdentity(canonicalPath: path), name: name, path: path,
                category: category, estimatedAllocatedBytes: UInt64(mb) * 1_000_000,
                evidence: name, detail: "~/Library/" + name,
                project: ProjectReference(name: "Global caches", root: "/Users/demo/Library")))
        }
        model.tool = nil
        model.disk = (512_000_000_000, 86_400_000_000)
        model.moveableIDs = Set(model.items.map(\.id))
        for item in model.items where item.name == "dist" || item.category == .simulatorData {
            model.moveableIDs.remove(item.id)
            model.moveBlocks[item.id] = "Review only"
        }
        model.recommended = [model.items[0].id, model.items[3].id]
        model.homeDiskIDs = model.moveableIDs
        model.selectedIDs = model.recommended
        let original = NSApp.appearance
        defer { NSApp.appearance = original }
        for dark in [false, true] {
            applyAppearance(dark ? "dark" : "light")
            let size = NSSize(width: 1160, height: 820)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Project Purge"
            window.toolbarStyle = .unifiedCompact
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: MainView(model: model).environment(\.colorScheme, dark ? .dark : .light))
            window.contentView = host
            window.setContentSize(size)
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
            if let toolbar = window.toolbar {
                if let divider = toolbar.items.firstIndex(where: { $0 is NSTrackingSeparatorToolbarItem }) {
                    toolbar.removeItem(at: divider)
                }
                toolbar.items.first(where: { $0.itemIdentifier.rawValue.hasSuffix(".toggleSidebar") })?.isNavigational = true
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let view = host.superview ?? host
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.94]))
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(dark ? "app-dark.jpg" : "app-light.jpg"))
            window.orderOut(nil)
        }
    }
}
