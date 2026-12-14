import Foundation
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

    // MARK: The signing profile wins: whatever the signer (Sideloadly, AltStore, xtool) named the group

    func testProfileGroupWinsOverAnyRenameRule() {
        // Sideloadly-style: a bundle id and group of its own choosing.
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas",
                                            bundleID: "com.example.atlas.7QH2K9",
                                            profileGroups: ["group.com.example.atlas.7QH2K9"]),
                       "group.com.example.atlas.7QH2K9")
        // Even when the bundle id looks like xtool's, the profile's real group is used.
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas",
                                            bundleID: "XTL-AB12.com.example.atlas",
                                            profileGroups: ["group.XTL-AB12.com.example.atlas"]),
                       "group.XTL-AB12.com.example.atlas")
    }

    func testProfilePicksTheGroupHoldingTheBuiltNameAndSkipsWildcards() {
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas", bundleID: "x.y",
                                            profileGroups: ["group.*", "group.other.thing",
                                                            "group.TEAM.com.example.atlas"]),
                       "group.TEAM.com.example.atlas")
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas", bundleID: "x.y",
                                            profileGroups: ["group.com.example.atlas", "group.other"]),
                       "group.com.example.atlas")
        XCTAssertEqual(AppGroupName.resolve(declared: "group.com.example.atlas", bundleID: "x.y",
                                            profileGroups: ["group.only.one"]),
                       "group.only.one")
    }

    func testReadsGroupsFromASignedProfileBlob() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Name</key><string>Atlas</string>
          <key>Entitlements</key><dict>
            <key>application-identifier</key><string>TEAM.com.example.atlas</string>
            <key>com.apple.security.application-groups</key>
            <array><string>group.com.example.atlas.7QH2K9</string></array>
          </dict>
        </dict></plist>
        """
        var blob = Data([0x30, 0x82, 0x1F, 0x00, 0x06, 0x09, 0x2A, 0x86])  // the signature wrapper's start
        blob.append(Data(xml.utf8))
        blob.append(Data([0xA0, 0x82, 0x0B, 0x00, 0x3C, 0x00]))  // its signature after the plist
        XCTAssertEqual(ProvisioningProfile.appGroups(profileData: blob), ["group.com.example.atlas.7QH2K9"])
    }

    func testUnreadableProfileGivesNoGroups() {
        XCTAssertEqual(ProvisioningProfile.appGroups(profileData: Data()), [])
        XCTAssertEqual(ProvisioningProfile.appGroups(profileData: Data("<?xml no end".utf8)), [])
        let noGroups = Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>Entitlements</key><dict/></dict></plist>".utf8)
        XCTAssertEqual(ProvisioningProfile.appGroups(profileData: noGroups), [])
    }
}
