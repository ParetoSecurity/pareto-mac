//
//  AppSignaturesCheckTests.swift
//  ParetoSecurityTests
//

import Defaults
@testable import Pareto_Security
import XCTest

class AppSignaturesCheckTests: XCTestCase {
    private var directory: URL!
    private var savedAllowList: [String] = []

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        savedAllowList = Defaults[.ignoredAppSignatures]
        Defaults.reset(.ignoredAppSignatures)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        Defaults[.ignoredAppSignatures] = savedAllowList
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

    // MARK: - Shims

    /// plutil is Apple-signed with an Info.plist embedded in the binary, so a
    /// generated bundle around it fails Info.plist validation like real launchers do.
    private let signedTool = URL(fileURLWithPath: "/usr/bin/plutil")

    private func makeBundle(_ name: String, executable: String, info extra: [String: Any] = [:]) throws -> URL {
        let app = directory.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("Contents/MacOS"),
            withIntermediateDirectories: true
        )
        var info: [String: Any] = [
            "CFBundleIdentifier": "niteo.co.tests.\(name)",
            "CFBundleExecutable": executable,
            "CFBundlePackageType": "APPL",
        ]
        info.merge(extra) { _, new in new }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    private func addResource(_ path: String, to app: URL) throws {
        let file = app.appendingPathComponent("Contents/Resources").appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
    }

    /// A bundle like the URL handlers command-line tools generate around their own binary.
    private func makeLauncher(_ name: String, executable: URL, info: [String: Any] = [:]) throws -> URL {
        let app = try makeBundle(name, executable: "tool", info: info)
        try FileManager.default.createSymbolicLink(
            at: app.appendingPathComponent("Contents/MacOS/tool"),
            withDestinationURL: executable
        )
        return app
    }

    func testLauncherForTrustedExecutableIsListedAndPasses() throws {
        let app = try makeLauncher("Handler", executable: signedTool)
        try addResource("app.icns", to: app)

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .shim(.launcher))
        let check = AppSignaturesCheck(searchDirectories: [directory])
        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 0 app(s)\n- Listed 1 web app(s) and launcher(s) of trusted apps")
    }

    func testLauncherHoldingACopyOfATrustedExecutableIsAShim() throws {
        let app = try makeBundle("Copy", executable: "tool")
        try FileManager.default.copyItem(at: signedTool, to: app.appendingPathComponent("Contents/MacOS/tool"))

        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .shim(.launcher))
    }

    func testBundleWithSymlinkedResourcesIsNotAShim() throws {
        let scripts = directory.appendingPathComponent("payload")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: scripts.appendingPathComponent("main.scpt"))
        for link in ["Contents/Resources", "Contents/Resources/en.lproj", "Contents/Resources/app.icns"] {
            let app = try makeLauncher("Linked", executable: signedTool)
            let target = app.appendingPathComponent(link)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: target, withDestinationURL: scripts)

            XCTAssertNil(AppSignaturesCheck.shimKind(of: app), link)
            try FileManager.default.removeItem(at: app)
        }
    }

    func testLauncherForUntrustedExecutableFails() throws {
        let tool = directory.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: signedTool, to: tool)
        try codesign(["--force", "--sign", "-", tool.path])
        let app = try makeLauncher("Fake", executable: tool)

        XCTAssertNotNil(AppSignaturesCheck.signatureStatus(of: app).failureReason)
    }

    func testBundleWithOtherCodeIsNotAShim() throws {
        for extra in ["Scripts/main.scpt", "helper.sh", "lib.dylib", "en.lproj/Main.nib"] {
            let app = try makeLauncher("Full", executable: signedTool)
            try addResource(extra, to: app)

            XCTAssertNil(AppSignaturesCheck.shimKind(of: app), extra)
            XCTAssertNotNil(AppSignaturesCheck.signatureStatus(of: app).failureReason, extra)
            try FileManager.default.removeItem(at: app)
        }
    }

    func testBundleWithSecondExecutableIsNotAShim() throws {
        let app = try makeLauncher("Two", executable: signedTool)
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/usr/bin/true"),
            to: app.appendingPathComponent("Contents/MacOS/other")
        )

        XCTAssertNil(AppSignaturesCheck.shimKind(of: app))
    }

    func testLauncherWithEnvironmentIsNotAShim() throws {
        let app = try makeLauncher(
            "Env",
            executable: signedTool,
            info: ["LSEnvironment": ["DYLD_INSERT_LIBRARIES": "/tmp/x.dylib"]]
        )

        XCTAssertNil(AppSignaturesCheck.shimKind(of: app))
    }

    func testAdHocSignedAppIsNotAShim() throws {
        let app = try makeApp("AdHoc")
        try codesign(["--force", "--sign", "-", app.path])

        XCTAssertNil(AppSignaturesCheck.shimKind(of: app))
    }

    // MARK: - Browser web apps

    private let browserID = "niteo.co.tests.browser"

    /// A browser bundle that ships `loader` as its web app loader.
    private func makeBrowser(loader: URL) throws -> URL {
        let browser = directory.appendingPathComponent("Browser.app")
        let helpers = browser.appendingPathComponent("Contents/Frameworks/Browser Framework.framework/Versions/1/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: loader, to: helpers.appendingPathComponent("app_mode_loader"))
        return browser
    }

    /// A web app like Chromium generates: a copy of the loader, signed ad hoc.
    private func makeWebApp(_ name: String, loader: URL, info extra: [String: Any] = [:]) throws -> URL {
        var info: [String: Any] = [
            "CrBundleIdentifier": browserID,
            "CrAppModeShortcutID": "abcdef",
            "LSEnvironment": ["MallocNanoZone": "0"],
        ]
        info.merge(extra) { _, new in new }
        let app = try makeBundle(name, executable: "app_mode_loader", info: info)
        try FileManager.default.copyItem(at: loader, to: app.appendingPathComponent("Contents/MacOS/app_mode_loader"))
        try addResource("app.icns", to: app)
        try addResource("en-US.lproj/InfoPlist.strings", to: app)
        try codesign(["--force", "--sign", "-", app.path])
        return app
    }

    private func webAppKind(_ app: URL, browser: URL?, trusted: Bool = true) -> AppSignaturesCheck.ShimKind? {
        AppSignaturesCheck.shimKind(
            of: app,
            browser: { $0 == self.browserID ? browser : nil },
            isTrusted: { _ in trusted }
        )
    }

    func testWebAppRunningTheBrowsersLoaderIsAShim() throws {
        let browser = try makeBrowser(loader: signedTool)
        let app = try makeWebApp("Site", loader: signedTool)

        XCTAssertEqual(AppSignaturesCheck.validity(of: app), errSecCSReqFailed)
        XCTAssertEqual(webAppKind(app, browser: browser), .webApp)
    }

    func testWebAppWithAnotherLoaderIsNotAShim() throws {
        let browser = try makeBrowser(loader: signedTool)
        let app = try makeWebApp("Site", loader: URL(fileURLWithPath: "/usr/bin/true"))

        XCTAssertNil(webAppKind(app, browser: browser))
    }

    func testWebAppNeedsAnInstalledTrustedBrowser() throws {
        let browser = try makeBrowser(loader: signedTool)
        let app = try makeWebApp("Site", loader: signedTool)

        XCTAssertNil(webAppKind(app, browser: nil))
        XCTAssertNil(webAppKind(app, browser: browser, trusted: false))
        // The real lookup finds no browser with this identifier
        XCTAssertEqual(AppSignaturesCheck.signatureStatus(of: app), .untrusted)
    }

    func testWebAppWithOtherEnvironmentOrFilesIsNotAShim() throws {
        let browser = try makeBrowser(loader: signedTool)
        let environment = try makeWebApp(
            "Env",
            loader: signedTool,
            info: ["LSEnvironment": ["MallocNanoZone": "0", "DYLD_INSERT_LIBRARIES": "/tmp/x.dylib"]]
        )
        let files = try makeWebApp("Files", loader: signedTool)
        try addResource("run.sh", to: files)

        XCTAssertNil(webAppKind(environment, browser: browser))
        XCTAssertNil(webAppKind(files, browser: browser))
    }

    func testLoaderMatchIgnoresOnlyTheSignature() throws {
        let copy = directory.appendingPathComponent("loader")
        try FileManager.default.copyItem(at: signedTool, to: copy)
        try codesign(["--force", "--sign", "-", copy.path])
        XCTAssertNotEqual(try Data(contentsOf: copy), try Data(contentsOf: signedTool))
        XCTAssertTrue(AppSignaturesCheck.loaderMatches(copy, anyOf: [signedTool]))

        // One changed byte of code
        var data = try Data(contentsOf: copy)
        data[data.count / 2] ^= 0xFF
        try data.write(to: copy)
        XCTAssertFalse(AppSignaturesCheck.loaderMatches(copy, anyOf: [signedTool]))

        XCTAssertFalse(AppSignaturesCheck.loaderMatches(copy, anyOf: []))
        XCTAssertNil(AppSignaturesCheck.unsignedDigests(of: directory.appendingPathComponent("Missing")))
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

    // MARK: - Allow list

    func testAllowedAppDoesNotFailTheCheck() throws {
        let app = try makeApp("Mine")
        try makeApp("Other")
        let check = check(statuses: ["Mine.app": .untrusted, "Other.app": .unsigned])
        Defaults[.ignoredAppSignatures] = [app.path]

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- Other.app: not signed")

        Defaults[.ignoredAppSignatures] = [app.path, directory.appendingPathComponent("Other.app").path]
        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- Verified 0 app(s)\n- Allowed 2 app(s) by you")
    }

    func testAllowListChangesApplyWithoutANewScan() throws {
        let app = try makeApp("Mine")
        var scans = 0
        let check = AppSignaturesCheck(searchDirectories: [directory]) { _ in
            scans += 1
            return .untrusted
        }
        XCTAssertFalse(check.checkPasses())

        Defaults[.ignoredAppSignatures] = [app.path]
        XCTAssertEqual(check.lastScan?.map(\.status), [.allowed])
        Defaults[.ignoredAppSignatures] = []
        XCTAssertEqual(check.lastScan?.map(\.status), [.untrusted])
        XCTAssertEqual(scans, 1)
    }

    func testAllowListOnlyChangesFailingApps() throws {
        let app = try makeApp("Good")
        let results: [AppSignaturesCheck.ScanResult] = [(app: app, status: .trusted)]

        let applied = AppSignaturesCheck.applyingAllowList(to: results, allowed: [app.path])

        XCTAssertEqual(applied.map(\.status), [.trusted])
    }

    func testAllowListMatchesTheSameAppThroughASymlink() throws {
        let app = try makeApp("Mine")
        let link = directory.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)

        XCTAssertTrue(AppSignaturesCheck.isAllowed(app, by: [link.path]))
        XCTAssertTrue(AppSignaturesCheck.isAllowed(app, by: [app.resolvingSymlinksInPath().path]))
        XCTAssertFalse(AppSignaturesCheck.isAllowed(app, by: [directory.appendingPathComponent("Other.app").path]))
        XCTAssertFalse(AppSignaturesCheck.isAllowed(app, by: ["Mine.app"]))
    }

    @MainActor
    func testViewModelAllowsAndRevokes() async throws {
        let app = try makeApp("Mine")
        let model = AppSignaturesViewModel(check: check(statuses: ["Mine.app": .untrusted]))
        await model.load()
        let row = try XCTUnwrap(model.needsReview.first)

        await model.allow(row)
        XCTAssertEqual(Defaults[.ignoredAppSignatures].count, 1)
        XCTAssertTrue(AppSignaturesCheck.isAllowed(app, by: Defaults[.ignoredAppSignatures]))
        XCTAssertTrue(model.needsReview.isEmpty)
        XCTAssertEqual(model.allowedByUser.map(\.url.lastPathComponent), ["Mine.app"])
        XCTAssertTrue(model.showRerunNotice)

        try await model.revoke(XCTUnwrap(model.allowedByUser.first))
        XCTAssertEqual(Defaults[.ignoredAppSignatures], [])
        XCTAssertEqual(model.needsReview.map(\.url.lastPathComponent), ["Mine.app"])
    }

    // MARK: - View model

    @MainActor
    func testViewModelGroupsApps() async throws {
        try makeApp("Good")
        try makeApp("Mine")
        try makeApp("Locked")
        try makeApp("Site")
        let model = AppSignaturesViewModel(
            check: check(statuses: ["Mine.app": .untrusted, "Locked.app": .unreadable, "Site.app": .shim(.webApp)])
        )

        await model.load()

        XCTAssertEqual(model.needsReview.map(\.url.lastPathComponent), ["Mine.app"])
        XCTAssertEqual(model.trusted.map(\.url.lastPathComponent), ["Good.app"])
        XCTAssertEqual(model.notChecked.map(\.url.lastPathComponent), ["Locked.app"])
        XCTAssertEqual(model.shims.map(\.url.lastPathComponent), ["Site.app"])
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
