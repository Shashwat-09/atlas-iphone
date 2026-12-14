import XCTest
@testable import AtlasKit

final class AppGroupNameTests: XCTestCase {
    func testKeepsTheBuiltNameWhenNotRenamed() {
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas", bundleID: "com.example.atlas"),
                       "group.com.example.atlas")
        XCTAssertEqual(AppGroupName.resolve(declared: "group.app.atlas.k3x9", bundleID: "app.atlas.k3x9.widgets"),
                       "group.app.atlas.k3x9")
    }

    func testFollowsXtoolsRenameInTheAppAndBothExtensions() {
        let want = "group.XTL-ABCD1234.com.example.atlas"
        for id in ["XTL-ABCD1234.com.example.atlas", "XTL-ABCD1234.com.example.atlas.widgets",
                   "XTL-ABCD1234.com.example.atlas.share"] {
            XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas", bundleID: id), want, id)
        }
    }

    func testAlreadyRenamedGroupTakesThisSignersPart() {
        XCTAssertEqual(AppGroupName.resolve(declared: "group.XTL-OLD.com.example.atlas",
                                            bundleID: "XTL-NEW.com.example.atlas"),
                       "group.XTL-NEW.com.example.atlas")
    }

    func testMissingValuesUseTheFallback() {
        XCTAssertEqual(AppGroupName.resolve(declared: nil, bundleID: nil), AppGroupName.fallback)
        XCTAssertEqual(AppGroupName.resolve(declared: "", bundleID: "XTL-AB12.com.example.atlas"),
                       "group.XTL-AB12.com.example.atlas")
    }
}
