import SwiftUI
import XCTest
@testable import ProjectPurgeCore
@testable import ProjectPurgeApp

@MainActor
final class ToolScreenTests: XCTestCase {
    private func model() -> AppModel {
        func group(_ agent: String, _ name: String, _ bytes: UInt64, _ age: Double, missing: Bool = false) -> AgentSessionGroup {
            AgentSessionGroup(agent: agent, name: name, projectPath: "/Users/demo/Projects/" + name, projectMissing: missing,
                revealPath: "/Users/demo/" + name, sessionCount: 3, sizeBytes: bytes,
                lastUsed: Date(timeIntervalSinceNow: -age * 86400))
        }
        let model = AppModel(autoScan: false, folders: [])
        model.sessions = AgentSessionsResult(groups: [group("Claude", "beta", 300, 9, missing: true),
            group("Codex", "alpha", 900, 40), group("Claude", "gamma", 500, 1)], issues: [])
        return model
    }

    func testSessionsSortFilterAndSearch() {
        let model = model()
        XCTAssertEqual(model.visibleSessions.map(\.name), ["alpha", "gamma", "beta"])
        model.sortSessions(by: .modified)
        XCTAssertEqual(model.visibleSessions.map(\.name), ["gamma", "beta", "alpha"])
        model.sortSessions(by: .name)
        XCTAssertEqual(model.visibleSessions.map(\.name), ["alpha", "beta", "gamma"])
        model.sessionFilter = .claude
        XCTAssertEqual(model.visibleSessions.map(\.name), ["beta", "gamma"])
        model.sessionFilter = .missing
        XCTAssertEqual(model.visibleSessions.map(\.name), ["beta"])
        model.sessionFilter = .all
        model.toolSearch = "GAMMA"
        XCTAssertEqual(model.visibleSessions.map(\.name), ["gamma"])
    }

    func testToolScreensKeepTheSelectionAndCategoriesLeaveThem() {
        let model = model()
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/p/node_modules"), name: "node_modules",
            path: "/p/node_modules", category: .buildFolder, estimatedAllocatedBytes: 1, detail: "")
        model.items = [item]
        model.selectedIDs = [item.id]
        model.tool = .protected
        model.toolSearch = "something else"
        XCTAssertEqual(model.selectedIDs, [item.id])
        model.category = nil
        XCTAssertTrue(model.tool == nil)
        model.category = PurgeCategory.sidebarOrder.last!
        model.moveSidebar(by: 1)
        XCTAssertEqual(model.tool, .history)
        model.moveSidebar(by: -1)
        XCTAssertTrue(model.tool == nil)
        XCTAssertEqual(model.category, PurgeCategory.sidebarOrder.last!)
    }

    func testToolScreensFitTheSmallestWindow() {
        _ = NSApplication.shared
        let model = model()
        for tool in Tool.allCases {
            let screen = NSHostingController(rootView: VStack(spacing: 0) { ToolScreen(tool: tool, model: model) })
            XCTAssertLessThanOrEqual(screen.sizeThatFits(in: CGSize(width: 720, height: 600)).width, 720)
            // The split view measures at no width; a tall answer pushes the whole window's content off the top.
            XCTAssertLessThanOrEqual(screen.sizeThatFits(in: .zero).height, 500)
        }
    }
}
