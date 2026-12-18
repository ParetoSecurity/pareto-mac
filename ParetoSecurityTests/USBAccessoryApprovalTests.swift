@testable import Pareto_Security
import XCTest

class USBAccessoryApprovalTests: XCTestCase {
    func testAlwaysAskPasses() {
        let check = USBAccessoryApprovalCheck(profileProvider: {
            [.init(value: 1, description: "Ask Every Time"), .init(value: 1, description: "Ask Every Time")]
        }, supportedDevice: { true }, managedBypass: { false })

        XCTAssertTrue(check.checkPasses())
        XCTAssertFalse(check.hasError)
    }

    func testDifferentSettingFails() {
        let otherSettings = [
            USBAccessoryApprovalCheck.Profile(value: 2, description: "Ask for New Accessories"),
            .init(value: 3, description: "Allow Automatically When Unlocked"),
            .init(value: 4, description: "Always Allow"),
        ]

        for setting in otherSettings {
            let check = USBAccessoryApprovalCheck(profileProvider: { [setting] }, supportedDevice: { true }, managedBypass: { false })
            XCTAssertFalse(check.checkPasses())
            XCTAssertFalse(check.hasError)
        }
    }

    func testMissingOrInconsistentProfilesReportError() {
        let profiles: [[USBAccessoryApprovalCheck.Profile]] = [
            [],
            [.init(value: nil, description: nil)],
            [.init(value: 1, description: "Ask Every Time"), .init(value: 2, description: "Ask for New Accessories")],
            [.init(value: 1, description: "Different label")],
        ]

        for sample in profiles {
            let check = USBAccessoryApprovalCheck(profileProvider: { sample }, supportedDevice: { true }, managedBypass: { false })
            XCTAssertFalse(check.checkPasses())
            XCTAssertTrue(check.hasError)
            XCTAssertEqual(check.Title, "Accessory approval could not be verified")
        }
    }

    func testManagedBypassReportsError() {
        let check = USBAccessoryApprovalCheck(profileProvider: {
            [.init(value: 1, description: "Ask Every Time")]
        }, supportedDevice: { true }, managedBypass: { true })

        XCTAssertFalse(check.checkPasses())
        XCTAssertTrue(check.hasError)
    }

    func testInfoURLPointsToCheckPage() {
        let check = USBAccessoryApprovalCheck(profileProvider: { [] }, supportedDevice: { true }, managedBypass: { false })

        XCTAssertEqual(check.infoURL.host, "paretosecurity.com")
        XCTAssertEqual(check.infoURL.path, "/check/381a59e9-63b2-4544-8c19-ba849a2de6a6")
    }
}
