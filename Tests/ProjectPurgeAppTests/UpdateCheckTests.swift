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
