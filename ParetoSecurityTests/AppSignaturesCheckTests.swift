//
//  AppSignaturesCheckTests.swift
//  ParetoSecurityTests
//

@testable import Pareto_Security
import XCTest

class AppSignaturesCheckTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Helpers

    @discardableResult
    private func makeApp(_ name: String, in parent: URL? = nil) throws -> URL {
        let app = (parent ?? directory).appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)

        let info: [String: Any] = [
            "CFBundleIdentifier": "niteo.co.tests.\(name)",
            "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL",
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))

        // A real Mach-O is needed for codesign to embed a signature
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: macOS.appendingPathComponent(name)
        )
        return app
    }

    private func codesign(_ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0, "codesign \(arguments.joined(separator: " ")) failed")
    }

    private func check(statuses: [String: AppSignaturesCheck.SignatureStatus]) -> AppSignaturesCheck {
        AppSignaturesCheck(searchDirectories: [directory]) { app in
            statuses[app.lastPathComponent] ?? .trusted
        }
    }

    // MARK: - Real signature validation

    func testAppleSignedAppIsTrusted() {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: calculator), .trusted)
    }

    func testUnsignedAppIsUnsigned() throws {
        let app = try makeApp("Unsigned")
        try codesign(["--remove-signature", app.path])

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .unsigned)
    }

    func testAdHocSignedAppIsUntrusted() throws {
        let app = try makeApp("AdHoc")
        try codesign(["--force", "--sign", "-", app.path])

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .untrusted)
    }

    func testAppModifiedAfterSigningIsInvalid() throws {
        let app = try makeApp("Tampered")
        try codesign(["--force", "--sign", "-", app.path])
        let plist = app.appendingPathComponent("Contents/Info.plist")
        var info = try XCTUnwrap(NSDictionary(contentsOf: plist) as? [String: Any])
        info["CFBundleIdentifier"] = "niteo.co.tests.Changed"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)

        guard case .invalid = AppSignaturesCheck.signatureStatus(of: app) else {
            return XCTFail("Expected an invalid signature")
        }
    }

    func testMissingAppIsUnreadable() {
        let missing = directory.appendingPathComponent("Missing.app")

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: missing), .unreadable)
    }

    func testWrappedBundleSymlinkDoesNotMakeAnAppTrusted() throws {
        let app = try makeApp("Disguised")
        try codesign(["--remove-signature", app.path])
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("WrappedBundle"),
            withDestinationURL: URL(fileURLWithPath: "/System/Applications/Calculator.app")
        )

        XCTAssertNotEqual(AppSignaturesCheck.signatureStatus(of: app), .trusted)
    }

    func testCheckFailsWithRealAdHocSignedApp() throws {
        let app = try makeApp("AdHoc")
        try codesign(["--force", "--sign", "-", app.path])
        let check = AppSignaturesCheck(searchDirectories: [directory])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- AdHoc.app: not signed with an Apple-issued certificate")
    }

    // MARK: - Generated URL handlers

    /// A background URL-handler bundle like the ones command-line tools generate.
    private func makeHandler(_ name: String, executable: URL, backgroundOnly: Bool = true) throws -> URL {
        let app = directory.appendingPathComponent("\(name).app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "niteo.co.tests.\(name)",
            "CFBundleExecutable": "tool",
            "CFBundlePackageType": "APPL",
            "LSBackgroundOnly": backgroundOnly,
            "CFBundleURLTypes": [["CFBundleURLName": "Deep Link", "CFBundleURLSchemes": ["pareto-test"]]],
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.createSymbolicLink(at: macOS.appendingPathComponent("tool"), withDestinationURL: executable)
        return app
    }

    /// plutil is Apple-signed with an Info.plist embedded in the binary, so a
    /// generated bundle around it fails Info.plist validation like real handlers do.
    private let signedTool = URL(fileURLWithPath: "/usr/bin/plutil")

    func testGeneratedURLHandlerForTrustedExecutableIsSkipped() throws {
        let app = try makeHandler("Handler", executable: signedTool)

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .urlHandler)
        let check = AppSignaturesCheck(searchDirectories: [directory])
        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 0 app(s)")
    }

    func testHandlerThatIsNotBackgroundOnlyIsInvalid() throws {
        let app = try makeHandler("Visible", executable: signedTool, backgroundOnly: false)

        guard case .invalid = AppSignaturesCheck.signatureStatus(of: app) else {
            return XCTFail("Expected an invalid signature")
        }
    }

    func testHandlerForUntrustedExecutableIsNotSkipped() throws {
        let tool = directory.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: signedTool, to: tool)
        try codesign(["--force", "--sign", "-", tool.path])
        let app = try makeHandler("Fake", executable: tool)

        let status = AppSignaturesCheck.signatureStatus(of: app)
        XCTAssertNotEqual(status, .urlHandler)
        XCTAssertNotNil(status.failureReason)
    }

    func testModifiedAppIsNotTreatedAsURLHandler() throws {
        let app = try makeApp("Tampered")
        try codesign(["--force", "--sign", "-", app.path])

        XCTAssertFalse(AppSignaturesCheck.isGeneratedURLHandler(app))
    }

    func testOnlyBackgroundURLHandlersDeclareOnlyURLHandling() {
        let urlTypes = [["CFBundleURLSchemes": ["x"]]]

        XCTAssertTrue(AppSignaturesCheck.declaresOnlyURLHandling(["LSBackgroundOnly": true, "CFBundleURLTypes": urlTypes]))
        XCTAssertFalse(AppSignaturesCheck.declaresOnlyURLHandling(["CFBundleURLTypes": urlTypes]))
        XCTAssertFalse(AppSignaturesCheck.declaresOnlyURLHandling(["LSBackgroundOnly": true]))
        XCTAssertFalse(AppSignaturesCheck.declaresOnlyURLHandling(
            ["LSBackgroundOnly": true, "CFBundleURLTypes": [["CFBundleURLSchemes": [String]()]]]
        ))
    }

    // MARK: - App discovery

    func testFindsAppsInSubfoldersButNotInsideOtherApps() throws {
        let top = try makeApp("Top")
        let vendor = directory.appendingPathComponent("Vendor")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        try makeApp("Nested", in: vendor)
        try makeApp("Helper", in: top.appendingPathComponent("Contents"))
        let deep = vendor.appendingPathComponent("Deep")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try makeApp("TooDeep", in: deep)

        let apps = AppSignaturesCheck(searchDirectories: [directory]).installedApps()

        XCTAssertEqual(apps.map(\.lastPathComponent), ["Top.app", "Nested.app"])
    }

    func testMissingSearchDirectoryIsIgnored() {
        let check = AppSignaturesCheck(searchDirectories: [directory.appendingPathComponent("nope")])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 0 app(s)")
    }

    // MARK: - Pass / fail classification

    func testPassesWhenAllAppsAreTrusted() throws {
        try makeApp("One")
        try makeApp("Two")
        let check = check(statuses: [:])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 2 app(s)")
    }

    func testFailsAndListsEveryUntrustedApp() throws {
        try makeApp("Good")
        try makeApp("AdHoc")
        try makeApp("Plain")
        try makeApp("Broken")
        let check = check(statuses: [
            "AdHoc.app": .untrusted,
            "Plain.app": .unsigned,
            "Broken.app": .invalid(reason: "modified"),
        ])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(
            check.details,
            """
            - AdHoc.app: not signed with an Apple-issued certificate
            - Broken.app: invalid signature (modified)
            - Plain.app: not signed
            """
        )
    }

    func testUnreadableAppDoesNotFailTheCheck() throws {
        try makeApp("Locked")
        let check = check(statuses: ["Locked.app": .unreadable])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 0 app(s)")
    }

    func testDetailsDoNotScanBeforeTheCheckRan() throws {
        try makeApp("One")
        var validations = 0
        let check = AppSignaturesCheck(searchDirectories: [directory]) { _ in
            validations += 1
            return .trusted
        }

        _ = check.details

        XCTAssertEqual(validations, 0)
    }

    func testDetailsReuseTheLastScan() throws {
        try makeApp("One")
        var validations = 0
        let check = AppSignaturesCheck(searchDirectories: [directory]) { _ in
            validations += 1
            return .untrusted
        }

        XCTAssertFalse(check.checkPasses())
        _ = check.details
        _ = check.details

        XCTAssertEqual(validations, 1)
    }

    // MARK: - View model

    @MainActor
    func testViewModelGroupsApps() async throws {
        try makeApp("Good")
        try makeApp("Mine")
        try makeApp("Locked")
        let model = AppSignaturesViewModel(
            check: check(statuses: ["Mine.app": .untrusted, "Locked.app": .unreadable])
        )

        await model.load()

        XCTAssertEqual(model.needsReview.map(\.url.lastPathComponent), ["Mine.app"])
        XCTAssertEqual(model.trusted.map(\.url.lastPathComponent), ["Good.app"])
        XCTAssertEqual(model.notChecked.map(\.url.lastPathComponent), ["Locked.app"])
    }

    @MainActor
    func testViewModelReusesTheLastScan() async throws {
        try makeApp("One")
        var validations = 0
        let check = AppSignaturesCheck(searchDirectories: [directory]) { _ in
            validations += 1
            return .trusted
        }
        _ = check.checkPasses()
        let model = AppSignaturesViewModel(check: check)

        await model.load()
        XCTAssertEqual(validations, 1)

        await model.load(rescan: true)
        XCTAssertEqual(validations, 2)
    }
}
