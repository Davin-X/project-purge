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

    /// A selected item that a filter hides could be trashed unnoticed.
    func testEveryFilterDeselectsHiddenItems() {
        let item = PurgeItem(identity: FindingIdentity(canonicalPath: "/p/node_modules"),
                             name: "node_modules", path: "/p/node_modules", category: .buildFolder,
                             estimatedAllocatedBytes: 1, detail: "")  // no date, so any age limit hides it
        // The scan that init starts cannot overwrite `items` while this test holds the main actor.
        let model = AppModel()
        model.items = [item]
        let hide: [(String, () -> Void)] = [
            ("category", { model.category = .packageCache }),
            ("search", { model.search = "no match" }),
            ("age", { model.ageFilter = .month1 }),
        ]
        for (filter, apply) in hide {
            model.category = nil
            model.search = ""
            model.ageFilter = .any
            model.selectedIDs = [item.id]
            apply()
            XCTAssertTrue(model.selectedIDs.isEmpty, "\(filter) filter kept a hidden item selected")
        }
    }
}
