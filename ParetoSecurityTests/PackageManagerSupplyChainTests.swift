//
//  PackageManagerSupplyChainTests.swift
//  Pareto Security
//

@testable import Pareto_Security
import XCTest

class PackageManagerSupplyChainTests: XCTestCase {
    func testPackageManagerSupplyChainPassesWithoutConfigs() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertTrue(check.checkPasses())
    }

    func testPackageManagerSupplyChainDoesNotRunWithoutConfigsOrBinaries() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])
        check.configure()

        XCTAssertFalse(check.isRunnable)
    }

    func testPackageManagerSupplyChainRunsWithDetectedBinary() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["npm"])
        check.configure()

        XCTAssertTrue(check.isRunnable)
        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc is missing")
    }

    func testPackageManagerSupplyChainRunsWithDetectedPnpmBinary() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["pnpm"])
        check.configure()

        XCTAssertTrue(check.isRunnable)
        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- pnpm config is missing (checked ~/Library/Preferences/pnpm/rc, ~/Library/Preferences/pnpm/config.yaml, ~/.config/pnpm/rc, ~/.config/pnpm/config.yaml)")
    }

    func testPackageManagerSupplyChainPassesWithProtectedConfigs() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pnpmDirectory = temporaryDirectory.appendingPathComponent("Library/Preferences/pnpm")
        let uvDirectory = temporaryDirectory.appendingPathComponent(".config/uv")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: uvDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        # npm accepts standard ini comments
        min-release-age=2 # trailing comment
        save-exact=true ; trailing comment
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
        try """
        minimumReleaseAge: 2880
        """.write(to: pnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        try """
        [install]
        minimumReleaseAge = 172800
        """.write(to: temporaryDirectory.appendingPathComponent(".bunfig.toml"), atomically: true, encoding: .utf8)
        try """
        [pip]
        exclude-newer = "2 days"
        """.write(to: uvDirectory.appendingPathComponent("uv.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [], packageManagerVersions: ["npm": "11.14.0"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, """
        - ~/.npmrc delays npm-compatible package releases
        - ~/Library/Preferences/pnpm/config.yaml delays pnpm package releases
        - ~/.bunfig.toml delays Bun package releases
        - ~/.config/uv/uv.toml excludes Python packages newer than 2 days
        """)
    }

    func testPackageManagerSupplyChainFailsWithUnprotectedConfigs() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pnpmDirectory = temporaryDirectory.appendingPathComponent("Library/Preferences/pnpm")
        let uvDirectory = temporaryDirectory.appendingPathComponent(".config/uv")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: uvDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=1
        minimum-release-age=2879
        save-exact=false
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
        try """
        minimumReleaseAge: 2879
        """.write(to: pnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        try """
        [install]
        minimumReleaseAge = 172799
        """.write(to: temporaryDirectory.appendingPathComponent(".bunfig.toml"), atomically: true, encoding: .utf8)
        try """
        [pip]
        exclude-newer = "1d"
        """.write(to: uvDirectory.appendingPathComponent("uv.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        let failures = check.validationFailures()

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(failures.count, 4)
        XCTAssertTrue(failures.contains("~/Library/Preferences/pnpm/config.yaml minimumReleaseAge is below 2880 minutes"))
    }

    func testPackageManagerSupplyChainPassesWithExplicitSaveExactFalse() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        save-exact=false
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [], packageManagerVersions: ["npm": "11.14.0"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc delays npm-compatible package releases")
    }

    func testPackageManagerSupplyChainFailsWithoutSaveExact() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc save-exact is not set; set it to true or false")
    }

    func testPackageManagerSupplyChainPassesWithMinimumReleaseAgeOnly() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimum-release-age=2880
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc delays npm-compatible package releases")
    }

    func testPackageManagerSupplyChainPassesWithMinimumReleaseAgeOnlyAndOldNpm() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimum-release-age=2880
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["npm"],
            packageManagerVersions: ["npm": "11.13.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc delays npm-compatible package releases")
    }

    func testPackageManagerSupplyChainFailsWithUnsupportedNpmVersion() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["npm"],
            packageManagerVersions: ["npm": "11.9.0"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- npm is older than 11.14.0 and does not enforce ~/.npmrc min-release-age")
    }

    func testPackageManagerSupplyChainFailsWithPrereleaseNpmVersion() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["npm"],
            packageManagerVersions: ["npm": "11.10.0-rc.1"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- npm is older than 11.14.0 and does not enforce ~/.npmrc min-release-age")
    }

    func testPackageManagerSupplyChainPassesWithSupportedNpmVersion() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["npm"],
            packageManagerVersions: ["npm": "11.14.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.npmrc delays npm-compatible package releases")
    }

    func testPackageManagerSupplyChainFailsWithUnknownNpmVersion() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        min-release-age=2
        save-exact=true
        """.write(to: temporaryDirectory.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["npm"],
            packageManagerVersions: ["npm": ""]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- npm version could not be determined, so ~/.npmrc min-release-age could not be verified")
    }

    func testPackageManagerSupplyChainComparesNpmVersions() {
        XCTAssertFalse(PackageManagerSupplyChainCheck.isVersion(nil, atLeast: "11.14.0"))
        XCTAssertFalse(PackageManagerSupplyChainCheck.isVersion("", atLeast: "11.14.0"))
        XCTAssertFalse(PackageManagerSupplyChainCheck.isVersion("11.10.0", atLeast: "11.14.0"))
        XCTAssertFalse(PackageManagerSupplyChainCheck.isVersion("11.14.0-rc.1", atLeast: "11.14.0"))
        XCTAssertTrue(PackageManagerSupplyChainCheck.isVersion("11.14.0", atLeast: "11.14.0"))
        XCTAssertTrue(PackageManagerSupplyChainCheck.isVersion("v11.14.0", atLeast: "11.14.0"))
        XCTAssertTrue(PackageManagerSupplyChainCheck.isVersion("12", atLeast: "11.14.0"))
    }

    func testPackageManagerSupplyChainValidatesWhichOutput() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let executable = temporaryDirectory.appendingPathComponent("npm")
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try "".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        XCTAssertEqual(PackageManagerSupplyChainCheck.executablePath(fromWhichOutput: executable.path), executable.path)
        XCTAssertNil(PackageManagerSupplyChainCheck.executablePath(fromWhichOutput: "npm not found"))
        XCTAssertNil(PackageManagerSupplyChainCheck.executablePath(fromWhichOutput: "npm"))
        XCTAssertNil(PackageManagerSupplyChainCheck.executablePath(fromWhichOutput: temporaryDirectory.appendingPathComponent("missing").path))
    }

    func testPackageManagerSupplyChainSearchesKnownInstallPrefixes() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: [],
            environment: ["PATH": "/some/injected/path"]
        )
        let directories = check.searchDirectories()

        XCTAssertTrue(directories.contains("/usr/bin"))
        XCTAssertTrue(directories.contains("/opt/homebrew/bin"))
        XCTAssertTrue(directories.contains("/usr/local/bin"))
        XCTAssertTrue(directories.contains(temporaryDirectory.appendingPathComponent(".bun/bin").path))
        XCTAssertTrue(directories.contains(temporaryDirectory.appendingPathComponent("Library/pnpm").path))
        XCTAssertFalse(directories.contains("/some/injected/path"))
        XCTAssertEqual(directories.count, Set(directories).count)
    }

    func testPackageManagerSupplyChainFindsPnpmInFallbackBinDirectory() throws {
        let home = try temporaryHome()
        try writeExecutables(["pnpm"], in: home.appendingPathComponent("Library/pnpm/bin"))
        let check = PackageManagerSupplyChainCheck(homeDirectory: home, systemInstallPrefixes: [])
        check.configure()

        XCTAssertTrue(check.isRunnable)
        XCTAssertFalse(check.checkPasses())
    }

    func testPackageManagerSupplyChainChecksCustomHomebrewVersion() throws {
        let home = try temporaryHome()
        let prefix = home.appendingPathComponent(".brew")
        let bin = prefix.appendingPathComponent("bin")
        try writeExecutables(["brew"], in: bin)
        try FileManager.default.createDirectory(at: prefix.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try "11.14.0\n".write(to: prefix.appendingPathComponent("lib/npm-version"), atomically: true, encoding: .utf8)
        let npm = bin.appendingPathComponent("npm")
        try "#!/bin/sh\n/bin/cat \"$HOME/.brew/lib/npm-version\"\n"
            .write(to: npm, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: npm.path)
        try "min-release-age=2\nsave-exact=true\n"
            .write(to: home.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(homeDirectory: home, systemInstallPrefixes: [])
        check.configure()

        XCTAssertTrue(check.isRunnable)
        XCTAssertTrue(check.checkPasses(), check.details)
    }

    func testCustomHomebrewPrefixValidatesEnvironment() throws {
        let home = try temporaryHome()
        let external = try temporaryHome()
        try writeExecutables(["brew"], in: home.appendingPathComponent("bin"))
        try writeExecutables(["brew"], in: external.appendingPathComponent("bin"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".brew"), withDestinationURL: home)

        XCTAssertTrue(HomebrewPrefix.customPrefixes(
            homeDirectory: home, environment: ["HOMEBREW_PREFIX": home.path]
        ).isEmpty)
        XCTAssertEqual(HomebrewPrefix.customPrefixes(
            homeDirectory: home, environment: ["HOMEBREW_PREFIX": external.path]
        ).count, 1)
    }

    func testPackageManagerSupplyChainPrefersUserShimsOverSystemBinaries() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        // A pyenv-managed pip must win over Apple's /usr/bin/pip3 stub, which
        // ships an old pip that cannot be upgraded.
        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])
        let directories = check.searchDirectories()
        let pyenvShims = try XCTUnwrap(directories.firstIndex(of: temporaryDirectory.appendingPathComponent(".pyenv/shims").path))
        let usrBin = try XCTUnwrap(directories.firstIndex(of: "/usr/bin"))
        let homebrew = try XCTUnwrap(directories.firstIndex(of: "/opt/homebrew/bin"))

        XCTAssertLessThan(pyenvShims, usrBin)
        XCTAssertLessThan(pyenvShims, homebrew)
    }

    // MARK: - Apple-bundled binaries (issue #352)

    /// Creates executables in a stand-in for /usr/bin and returns its path.
    private func appleBundledDirectory(in home: URL, binaries: [String]) throws -> String {
        let directory = home.appendingPathComponent(".local/bin")
        try writeExecutables(binaries, in: directory)
        return directory.path
    }

    private func writeExecutables(_ binaries: [String], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for binary in binaries {
            let executable = directory.appendingPathComponent(binary)
            try "#!/bin/sh\necho 1.0.0\n".write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
    }

    func testAppleBundledBinariesAloneDoNotRequireConfigs() throws {
        let home = try temporaryHome()
        let apple = try appleBundledDirectory(in: home, binaries: ["pip3", "bundle", "bundler"])
        let check = PackageManagerSupplyChainCheck(
            homeDirectory: home,
            installedBinaries: ["pip3", "bundle", "bundler"],
            appleBundledDirectories: [apple],
            systemInstallPrefixes: []
        )
        check.configure()

        XCTAssertTrue(check.checkPasses(), check.details)
        XCTAssertFalse(check.hasError)
        XCTAssertFalse(check.isRunnable)
        XCTAssertEqual(check.details, """
        - \(apple)/pip3 ships with macOS and cannot be upgraded, so it is not checked
        - \(apple)/bundle ships with macOS and cannot be upgraded, so it is not checked
        """)
    }

    func testAppleBundledPipDoesNotFailVersionGate() throws {
        let home = try temporaryHome()
        let apple = try appleBundledDirectory(in: home, binaries: ["pip3"])
        let pipConfig = home.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipConfig, withIntermediateDirectories: true)
        try "[install]\nuploaded-prior-to = P2D\n".write(to: pipConfig.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(
            homeDirectory: home,
            installedBinaries: ["pip3"],
            appleBundledDirectories: [apple],
            systemInstallPrefixes: []
        )

        XCTAssertTrue(check.checkPasses(), check.details)
        XCTAssertFalse(check.hasError)
    }

    func testAppleBundledPipStillFailsWeakConfig() throws {
        let home = try temporaryHome()
        let apple = try appleBundledDirectory(in: home, binaries: ["pip3"])
        let pipConfig = home.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipConfig, withIntermediateDirectories: true)
        try "[install]\nuploaded-prior-to = P1D\n".write(to: pipConfig.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(
            homeDirectory: home,
            installedBinaries: ["pip3"],
            appleBundledDirectories: [apple],
            systemInstallPrefixes: []
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pip/pip.conf uploaded-prior-to is below 2 days; set it to at least P2D")
    }

    func testUserInstalledCopyNextToAppleBundledOneIsStillChecked() throws {
        let home = try temporaryHome()
        let apple = try appleBundledDirectory(in: home, binaries: ["pip3", "bundle"])
        try writeExecutables(["pip3", "bundle"], in: home.appendingPathComponent(".pyenv/shims"))
        let pipConfig = home.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipConfig, withIntermediateDirectories: true)
        try "[install]\nuploaded-prior-to = P2D\n".write(to: pipConfig.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(
            homeDirectory: home,
            installedBinaries: ["pip3", "bundle"],
            packageManagerVersions: ["pip3": "pip 21.2.4 from /usr/lib/pip (python 3.9)"],
            appleBundledDirectories: [apple],
            systemInstallPrefixes: []
        )
        check.configure()

        XCTAssertTrue(check.isRunnable)
        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, """
        - pip3 is older than 26.1.0 and does not enforce ~/.config/pip/pip.conf uploaded-prior-to
        - ~/.bundle/config is missing
        """)
    }

    func testRealAppleDirectoriesAreTreatedAsBundledByDefault() {
        XCTAssertEqual(PackageManagerSupplyChainCheck().appleBundledDirectories, ["/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    }

    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    func testPackageManagerVersionsRejectFailedCommandsAndBlockWrites() throws {
        for binary in ["npm", "pip", "pip3"] {
            let home = try temporaryHome()
            let bin = home.appendingPathComponent(".local/bin")
            let pipConfig = home.appendingPathComponent(".config/pip")
            let marker = home.appendingPathComponent("executed")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: pipConfig, withIntermediateDirectories: true)
            if binary == "npm" {
                try "min-release-age=2\nsave-exact=true\n".write(to: home.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
            } else {
                try "[install]\nuploaded-prior-to=P2D\n".write(to: pipConfig.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)
            }
            let executable = bin.appendingPathComponent(binary)
            try "#!/bin/sh\n/usr/bin/touch '\(marker.path)'\necho '99.0.0' >&2\nexit 7\n"
                .write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let check = PackageManagerSupplyChainCheck(homeDirectory: home, installedBinaries: [binary])

            XCTAssertFalse(check.checkPasses(), binary)
            XCTAssertTrue(check.hasError, binary)
            XCTAssertTrue(check.details.contains("version could not be determined"), binary)
            XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), binary)
        }
    }

    func testVersionDependentConfigCannotPassWithUndiscoveredBinary() throws {
        let home = try temporaryHome()
        try "min-release-age=2\nsave-exact=true\n".write(to: home.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(homeDirectory: home, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertTrue(check.hasError)
        XCTAssertTrue(check.details.contains("version could not be determined"))
    }

    func testVersionGateFailureNamesTheCheckedBinary() throws {
        let home = try temporaryHome()
        let bin = home.appendingPathComponent(".local/bin")
        try writeExecutables(["yarn"], in: bin)
        try "npmMinimalAgeGate: 2d\n".write(to: home.appendingPathComponent(".yarnrc.yml"), atomically: true, encoding: .utf8)
        let check = PackageManagerSupplyChainCheck(homeDirectory: home, installedBinaries: ["yarn"], systemInstallPrefixes: [])
        let yarn = (bin.appendingPathComponent("yarn").path as NSString).abbreviatingWithTildeInPath

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- \(yarn) is older than 4.11.0 and does not enforce ~/.yarnrc.yml npmMinimalAgeGate")
    }

    func testAllVersionGatedManagersCanPassWithSandboxedCommands() throws {
        let fixtures: [(String, String, String)] = [
            ("npm", ".npmrc", "min-release-age=2\nsave-exact=true\n"),
            ("yarn", ".yarnrc.yml", "npmMinimalAgeGate: 2d\n"),
            ("pip", ".config/pip/pip.conf", "[install]\nuploaded-prior-to=P2D\n"),
            ("pip3", ".config/pip/pip.conf", "[install]\nuploaded-prior-to=P2D\n"),
            ("poetry", ".config/pypoetry/config.toml", "[solver]\nmin-release-age=2\n"),
            ("pdm", ".config/pdm/config.toml", "[strategy]\nexclude-newer=\"2d\"\n"),
            ("conda", ".condarc", "solver: classic\nexclude_newer: 2d\n"),
            ("bundle", ".bundle/config", "BUNDLE_COOLDOWN: 2\n"),
            ("bundler", ".bundle/config", "BUNDLE_COOLDOWN: 2\n"),
        ]
        for (binary, configPath, config) in fixtures {
            let home = try temporaryHome()
            let bin = home.appendingPathComponent(".local/bin")
            let configFile = home.appendingPathComponent(configPath)
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try config.write(to: configFile, atomically: true, encoding: .utf8)
            let executable = bin.appendingPathComponent(binary)
            try "#!/bin/sh\necho 99.0.0\n".write(to: executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let check = PackageManagerSupplyChainCheck(homeDirectory: home, installedBinaries: [binary])

            XCTAssertTrue(check.checkPasses(), "\(binary): \(check.details)")
            XCTAssertFalse(check.hasError, binary)
        }
    }

    /// fnm keeps Node.js in ~/.local/share/fnm by default and in Application
    /// Support for older installs; the default alias links to the version.
    func testReadsNpmVersionFromFnmDirectories() throws {
        for base in [".local/share/fnm", "Library/Application Support/fnm"] {
            let home = try temporaryHome().resolvingSymlinksInPath()
            let fnm = home.appendingPathComponent(base)
            let installation = fnm.appendingPathComponent("node-versions/v24.0.0/installation")
            let bin = installation.appendingPathComponent("bin")
            for directory in [bin, installation.appendingPathComponent("lib"), fnm.appendingPathComponent("aliases")] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try FileManager.default.createSymbolicLink(at: fnm.appendingPathComponent("aliases/default"), withDestinationURL: installation)
            // Like npm, the executable needs files next to it, not only itself.
            try "99.0.0".write(to: installation.appendingPathComponent("lib/version"), atomically: true, encoding: .utf8)
            let npm = bin.appendingPathComponent("npm")
            try "#!/bin/sh\ncat \"$(dirname \"$0\")/../lib/version\"\n".write(to: npm, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: npm.path)
            try "min-release-age=2\nsave-exact=true\n".write(to: home.appendingPathComponent(".npmrc"), atomically: true, encoding: .utf8)
            let check = PackageManagerSupplyChainCheck(homeDirectory: home, installedBinaries: ["npm"], systemInstallPrefixes: [])

            XCTAssertTrue(check.checkPasses(), "\(base): \(check.details)")
            XCTAssertFalse(check.hasError, base)
        }
    }

    func testSandboxedCommandsCannotReadPrivateFilesOrFollowInstallationSymlinks() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        let secret = home.appendingPathComponent("private-data")
        try "private-marker".write(to: secret, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".pyenv"), withDestinationURL: home)
        for target in [secret.path, home.appendingPathComponent(".pyenv/private-data").path] {
            let output = CheckCommand.run(app: "/bin/cat", args: [target], homeDirectory: home)
            XCTAssertNil(output, target)
        }
    }

    func testSandboxedCommandsDoNotInheritParentEnvironment() throws {
        let home = try temporaryHome()
        let output = try XCTUnwrap(CheckCommand.run(app: "/usr/bin/env", args: [], homeDirectory: home))
        let keys = Set(output.components(separatedBy: .newlines).compactMap { $0.split(separator: "=").first.map(String.init) })
        XCTAssertEqual(keys, ["HOME", "LANG", "LOGNAME", "PATH", "TMPDIR", "USER"])
    }

    func testSandboxedCommandsCanOnlyWriteToPrivateTemporaryDirectory() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        let marker = home.appendingPathComponent("written")
        let output = try XCTUnwrap(CheckCommand.run(
            app: "/bin/sh",
            args: ["-c", "echo written > \"$TMPDIR/file\" && cat \"$TMPDIR/file\" && echo \"$TMPDIR\"; "
                + "echo x > '\(marker.path)' || echo home-blocked; echo x > \"$TMPDIR/../outside\" || echo parent-blocked"],
            homeDirectory: home
        ))
        let lines = output.components(separatedBy: .newlines)
        let temporaryDirectory = try XCTUnwrap(lines.dropFirst().first)

        XCTAssertEqual(lines.first, "written")
        XCTAssertTrue(output.contains("home-blocked"))
        XCTAssertTrue(output.contains("parent-blocked"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryDirectory))
    }

    func testSandboxedCommandsReadOnlyCorepackCacheAndGitConfig() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        let readable = [".cache/node/corepack/lastKnownGood.json", ".config/git/config", ".gitconfig"]
        let blocked = [".cache/huggingface/token", ".config/git/credentials", ".gitconfig.local"]
        for path in readable + blocked {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try path.write(to: file, atomically: true, encoding: .utf8)
        }

        for path in readable {
            let output = CheckCommand.run(app: "/bin/cat", args: [home.appendingPathComponent(path).path], homeDirectory: home)
            XCTAssertEqual(output, path)
        }
        for path in blocked {
            XCTAssertNil(CheckCommand.run(app: "/bin/cat", args: [home.appendingPathComponent(path).path], homeDirectory: home),
                         path)
        }
    }

    func testSandboxedCommandsReadHomeRootMiseConfig() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        for path in [".mise.toml", "mise.toml", ".config/mise.toml", "mise/config.toml"] {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try path.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(CheckCommand.run(app: "/bin/cat", args: [file.path], homeDirectory: home), path)
        }
    }

    /// Dotfiles managers symlink config out of a repository; mise, npm and
    /// Bundler fail outright when they cannot read their config.
    func testSandboxedCommandsFollowSymlinkedConfigFilesOnly() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        let dotfiles = home.appendingPathComponent("dotfiles")
        try FileManager.default.createDirectory(at: dotfiles.appendingPathComponent("mise"), withIntermediateDirectories: true)
        try "npmrc".write(to: dotfiles.appendingPathComponent("npmrc"), atomically: true, encoding: .utf8)
        try "sibling".write(to: dotfiles.appendingPathComponent("sibling"), atomically: true, encoding: .utf8)
        try "mise".write(to: dotfiles.appendingPathComponent("mise/config.toml"), atomically: true, encoding: .utf8)
        try "pip".write(to: dotfiles.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config/pip"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".npmrc"), withDestinationURL: dotfiles.appendingPathComponent("npmrc"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".config/mise"), withDestinationURL: dotfiles.appendingPathComponent("mise"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".config/pip/pip.conf"), withDestinationURL: dotfiles.appendingPathComponent("pip.conf"))

        func cat(_ path: String) -> String? {
            CheckCommand.run(app: "/bin/cat", args: [home.appendingPathComponent(path).path], homeDirectory: home)
        }
        XCTAssertEqual(cat(".npmrc"), "npmrc")
        XCTAssertEqual(cat(".config/mise/config.toml"), "mise")
        XCTAssertEqual(cat(".config/pip/pip.conf"), "pip")
        XCTAssertNil(cat("dotfiles/sibling"))
    }

    func testSandboxedCommandsIgnoreConfigDirectoriesLinkedToHome() throws {
        let home = try temporaryHome().resolvingSymlinksInPath()
        try "private-marker".write(to: home.appendingPathComponent("private-data"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".config"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".config/mise"), withDestinationURL: home)

        for path in ["private-data", ".config/mise/private-data"] {
            XCTAssertNil(CheckCommand.run(app: "/bin/cat", args: [home.appendingPathComponent(path).path], homeDirectory: home), path)
        }
    }

    func testPackageManagerSupplyChainUsesPnpmXDGConfigHome() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let xdgDirectory = temporaryDirectory.appendingPathComponent("xdg")
        let pnpmDirectory = xdgDirectory.appendingPathComponent("pnpm")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimumReleaseAge: 2880
        """.write(to: pnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pnpm"],
            environment: ["XDG_CONFIG_HOME": xdgDirectory.path]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- $XDG_CONFIG_HOME/pnpm/config.yaml delays pnpm package releases")
    }

    func testPackageManagerSupplyChainUsesDarwinPnpmConfigHomeYamlFallback() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pnpmDirectory = temporaryDirectory.appendingPathComponent(".config/pnpm")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimumReleaseAge: 2880
        """.write(to: pnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["pnpm"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pnpm/config.yaml delays pnpm package releases")
    }

    func testPackageManagerSupplyChainUsesPnpmXDGConfigHomeRc() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let xdgDirectory = temporaryDirectory.appendingPathComponent("xdg")
        let pnpmDirectory = xdgDirectory.appendingPathComponent("pnpm")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        ; pnpm 10 writes rc-style config
        minimum-release-age=2880 # trailing comment
        """.write(to: pnpmDirectory.appendingPathComponent("rc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pnpm"],
            environment: ["XDG_CONFIG_HOME": xdgDirectory.path]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- $XDG_CONFIG_HOME/pnpm/rc delays pnpm package releases")
    }

    func testPackageManagerSupplyChainUsesActivePnpmConfig() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let xdgDirectory = temporaryDirectory.appendingPathComponent("xdg")
        let pnpmDirectory = xdgDirectory.appendingPathComponent("pnpm")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimumReleaseAge: 2879
        """.write(to: pnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)
        try """
        minimum-release-age=2880
        """.write(to: pnpmDirectory.appendingPathComponent("rc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pnpm"],
            environment: ["XDG_CONFIG_HOME": xdgDirectory.path]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- $XDG_CONFIG_HOME/pnpm/rc delays pnpm package releases")
    }

    func testPackageManagerSupplyChainUsesDarwinPnpmConfigHomeRc() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pnpmDirectory = temporaryDirectory.appendingPathComponent(".config/pnpm")
        try FileManager.default.createDirectory(at: pnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimum-release-age=2880
        """.write(to: pnpmDirectory.appendingPathComponent("rc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["pnpm"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pnpm/rc delays pnpm package releases")
    }

    func testPackageManagerSupplyChainAcceptsTopLevelUvExcludeNewer() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let uvDirectory = temporaryDirectory.appendingPathComponent(".config/uv")
        try FileManager.default.createDirectory(at: uvDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        exclude-newer = "2 days"
        """.write(to: uvDirectory.appendingPathComponent("uv.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["uv"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/uv/uv.toml excludes Python packages newer than 2 days")
    }

    func testPackageManagerSupplyChainIgnoresRelativePnpmXDGConfigHome() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaultPnpmDirectory = temporaryDirectory.appendingPathComponent("Library/Preferences/pnpm")
        try FileManager.default.createDirectory(at: defaultPnpmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        minimumReleaseAge: 2880
        """.write(to: defaultPnpmDirectory.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pnpm"],
            environment: ["XDG_CONFIG_HOME": "relative/path"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/Library/Preferences/pnpm/config.yaml delays pnpm package releases")
    }

    func testPackageManagerSupplyChainFailsWithPypircCredentials() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [distutils]
        index-servers =
            pypi

        [pypi]
        username = __token__
        password = pypi-secret
        """.write(to: temporaryDirectory.appendingPathComponent(".pypirc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.pypirc contains plaintext credentials")
    }

    func testPackageManagerSupplyChainRequiresYarnrcForYarn() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["yarn"])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.yarnrc.yml is missing")
    }

    func testPackageManagerSupplyChainPassesWithYarnAgeGate() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        npmMinimalAgeGate: "2d"
        """.write(to: temporaryDirectory.appendingPathComponent(".yarnrc.yml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["yarn"],
            packageManagerVersions: ["yarn": "4.11.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.yarnrc.yml delays Yarn package releases")
    }

    func testPackageManagerSupplyChainPassesWithYarnAgeGateInMinutes() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        npmMinimalAgeGate: 2880
        """.write(to: temporaryDirectory.appendingPathComponent(".yarnrc.yml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["yarn"],
            packageManagerVersions: ["yarn": "4.11.0"]
        )

        XCTAssertTrue(check.checkPasses())
    }

    func testPackageManagerSupplyChainFailsWithLowYarnAgeGate() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        npmMinimalAgeGate: "1d"
        """.write(to: temporaryDirectory.appendingPathComponent(".yarnrc.yml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.yarnrc.yml npmMinimalAgeGate is below 2 days; set it to at least 2d or 2880")
    }

    func testPackageManagerSupplyChainFailsWithLegacyYarn() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        npmMinimalAgeGate: "2d"
        """.write(to: temporaryDirectory.appendingPathComponent(".yarnrc.yml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["yarn"],
            packageManagerVersions: ["yarn": "1.22.22"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- yarn is older than 4.11.0 and does not enforce ~/.yarnrc.yml npmMinimalAgeGate")
    }

    func testPackageManagerSupplyChainRequiresPipConfForPip() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["pip"])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pip/pip.conf is missing")
    }

    func testPackageManagerSupplyChainPassesWithPipCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pipDirectory = temporaryDirectory.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [install]
        uploaded-prior-to = P2D
        """.write(to: pipDirectory.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pip"],
            packageManagerVersions: ["pip": "pip 26.1.0 from /usr/lib/pip (python 3.13)"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pip/pip.conf delays pip package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowPipCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pipDirectory = temporaryDirectory.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [install]
        uploaded-prior-to = P1D
        """.write(to: pipDirectory.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pip/pip.conf uploaded-prior-to is below 2 days; set it to at least P2D")
    }

    func testPackageManagerSupplyChainFailsWithStalePipTimestamp() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pipDirectory = temporaryDirectory.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [install]
        uploaded-prior-to = 2026-03-27
        """.write(to: pipDirectory.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pip/pip.conf uploaded-prior-to is an absolute timestamp that goes stale; set it to a duration like P2D")
    }

    func testPackageManagerSupplyChainFailsWithOldPip() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pipDirectory = temporaryDirectory.appendingPathComponent(".config/pip")
        try FileManager.default.createDirectory(at: pipDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [install]
        uploaded-prior-to = P2D
        """.write(to: pipDirectory.appendingPathComponent("pip.conf"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pip"],
            packageManagerVersions: ["pip": "pip 26.0.0 from /usr/lib/pip (python 3.13)"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- pip is older than 26.1.0 and does not enforce ~/.config/pip/pip.conf uploaded-prior-to")
    }

    func testPackageManagerSupplyChainPassesWithPoetryCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let poetryDirectory = temporaryDirectory.appendingPathComponent(".config/pypoetry")
        try FileManager.default.createDirectory(at: poetryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [solver]
        min-release-age = 2
        """.write(to: poetryDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["poetry"],
            packageManagerVersions: ["poetry": "Poetry 2.4.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pypoetry/config.toml delays Poetry package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowPoetryCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let poetryDirectory = temporaryDirectory.appendingPathComponent(".config/pypoetry")
        try FileManager.default.createDirectory(at: poetryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [solver]
        min-release-age = 1
        """.write(to: poetryDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pypoetry/config.toml solver.min-release-age is below 2 days; set it to at least 2")
    }

    func testPackageManagerSupplyChainPassesWithPoetryApplicationSupportConfig() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let poetryDirectory = temporaryDirectory.appendingPathComponent("Library/Application Support/pypoetry")
        try FileManager.default.createDirectory(at: poetryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [solver]
        min-release-age = 2
        """.write(to: poetryDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["poetry"],
            packageManagerVersions: ["poetry": "Poetry 2.4.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/Library/Application Support/pypoetry/config.toml delays Poetry package releases")
    }

    func testPackageManagerSupplyChainFailsWithOldPoetryApplicationSupportConfig() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let poetryDirectory = temporaryDirectory.appendingPathComponent("Library/Application Support/pypoetry")
        try FileManager.default.createDirectory(at: poetryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [solver]
        min-release-age = 2
        """.write(to: poetryDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["poetry"],
            packageManagerVersions: ["poetry": "Poetry 2.3.0"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- poetry is older than 2.4.0 and does not enforce ~/Library/Application Support/pypoetry/config.toml solver.min-release-age")
    }

    func testPackageManagerSupplyChainRequiresApplicationSupportConfigForPoetryAndPdm() {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["poetry", "pdm"])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, """
        - ~/Library/Application Support/pypoetry/config.toml is missing
        - ~/Library/Application Support/pdm/config.toml is missing
        """)
    }

    func testPackageManagerSupplyChainFailsWithLowPdmApplicationSupportConfig() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pdmDirectory = temporaryDirectory.appendingPathComponent("Library/Application Support/pdm")
        try FileManager.default.createDirectory(at: pdmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [strategy]
        exclude-newer = "1d"
        """.write(to: pdmDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/Library/Application Support/pdm/config.toml strategy.exclude-newer is below 2 days; set it to at least 2d")
    }

    func testPackageManagerSupplyChainPassesWithPdmCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pdmDirectory = temporaryDirectory.appendingPathComponent(".config/pdm")
        try FileManager.default.createDirectory(at: pdmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [strategy]
        exclude-newer = "2d"
        """.write(to: pdmDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["pdm"],
            packageManagerVersions: ["pdm": "PDM 2.27.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pdm/config.toml delays PDM package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowPdmCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pdmDirectory = temporaryDirectory.appendingPathComponent(".config/pdm")
        try FileManager.default.createDirectory(at: pdmDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [strategy]
        exclude-newer = "1d"
        """.write(to: pdmDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/pdm/config.toml strategy.exclude-newer is below 2 days; set it to at least 2d")
    }

    func testPackageManagerSupplyChainPassesWithCondaCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        solver: classic
        exclude_newer: 2d
        """.write(to: temporaryDirectory.appendingPathComponent(".condarc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["conda"],
            packageManagerVersions: ["conda": "conda 26.9.0"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.condarc delays conda package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowCondaCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        solver: classic
        exclude_newer: 1d
        """.write(to: temporaryDirectory.appendingPathComponent(".condarc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.condarc exclude_newer is below 2 days; set it to at least 2d")
    }

    func testPackageManagerSupplyChainFailsWithCondaDefaultSolver() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        exclude_newer: 2d
        """.write(to: temporaryDirectory.appendingPathComponent(".condarc"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["conda"],
            packageManagerVersions: ["conda": "conda 26.9.0"]
        )

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.condarc solver must be classic; the default solver does not support exclude_newer")
    }

    func testPackageManagerSupplyChainPassesWithBundlerCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundleDirectory = temporaryDirectory.appendingPathComponent(".bundle")
        try FileManager.default.createDirectory(at: bundleDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        ---
        BUNDLE_COOLDOWN: 2
        """.write(to: bundleDirectory.appendingPathComponent("config"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(
            homeDirectory: temporaryDirectory,
            installedBinaries: ["bundle"],
            packageManagerVersions: ["bundle": "Bundler version 4.0.13"]
        )

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.bundle/config delays Bundler package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowBundlerCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundleDirectory = temporaryDirectory.appendingPathComponent(".bundle")
        try FileManager.default.createDirectory(at: bundleDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        ---
        BUNDLE_COOLDOWN: 1
        """.write(to: bundleDirectory.appendingPathComponent("config"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.bundle/config BUNDLE_COOLDOWN is below 2 days; set it to at least 2 with bundle config set --global cooldown 2")
    }

    func testPackageManagerSupplyChainPassesWithHexCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let hexDirectory = temporaryDirectory.appendingPathComponent(".hex")
        try FileManager.default.createDirectory(at: hexDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        {cooldown,<<"2d">>}.
        """.write(to: hexDirectory.appendingPathComponent("hex.config"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["mix"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.hex/hex.config delays Hex package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowHexCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let hexDirectory = temporaryDirectory.appendingPathComponent(".hex")
        try FileManager.default.createDirectory(at: hexDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        {cooldown,<<"1d">>}.
        """.write(to: hexDirectory.appendingPathComponent("hex.config"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.hex/hex.config cooldown is below 2 days; set it to at least 2d with mix hex.config cooldown 2d")
    }

    func testPackageManagerSupplyChainPassesWithMiseCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let miseDirectory = temporaryDirectory.appendingPathComponent(".config/mise")
        try FileManager.default.createDirectory(at: miseDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [settings]
        minimum_release_age = "2d"
        """.write(to: miseDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["mise"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/mise/config.toml delays mise package releases")
    }

    func testPackageManagerSupplyChainFailsWithLowMiseCooldown() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let miseDirectory = temporaryDirectory.appendingPathComponent(".config/mise")
        try FileManager.default.createDirectory(at: miseDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [settings]
        minimum_release_age = "1d"
        """.write(to: miseDirectory.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: [])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/mise/config.toml settings.minimum_release_age is below 2 days; set it to at least 2d")
    }

    func testPackageManagerSupplyChainAcceptsUvIsoDuration() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let uvDirectory = temporaryDirectory.appendingPathComponent(".config/uv")
        try FileManager.default.createDirectory(at: uvDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        exclude-newer = "P2D"
        """.write(to: uvDirectory.appendingPathComponent("uv.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["uv"])

        XCTAssertTrue(check.checkPasses())
    }

    func testPackageManagerSupplyChainFailsWithStaleUvTimestamp() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let uvDirectory = temporaryDirectory.appendingPathComponent(".config/uv")
        try FileManager.default.createDirectory(at: uvDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        exclude-newer = "2026-03-27T00:00:00Z"
        """.write(to: uvDirectory.appendingPathComponent("uv.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["uv"])

        XCTAssertFalse(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.config/uv/uv.toml exclude-newer is an absolute timestamp that goes stale; set it to a relative duration like 2 days")
    }

    func testPackageManagerSupplyChainAcceptsBunfigDurations() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        try """
        [install]
        minimumReleaseAge = "2d"
        """.write(to: temporaryDirectory.appendingPathComponent(".bunfig.toml"), atomically: true, encoding: .utf8)

        let check = PackageManagerSupplyChainCheck(homeDirectory: temporaryDirectory, installedBinaries: ["bun"])

        XCTAssertTrue(check.checkPasses())
        XCTAssertEqual(check.details, "- ~/.bunfig.toml delays Bun package releases")
    }

    func testPackageManagerSupplyChainExtractsVersionTokens() {
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "11.10.0"), "11.10.0")
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "pip 26.1.0 from /usr/lib/pip (python 3.13)"), "26.1.0")
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "Bundler version 2.6.7"), "2.6.7")
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "conda 26.9.0"), "26.9.0")
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "Poetry 2.4.0"), "2.4.0")
        XCTAssertNil(PackageManagerSupplyChainCheck.versionToken(from: "  \n"))
        XCTAssertEqual(PackageManagerSupplyChainCheck.versionToken(from: "11.10.0-rc.1"), "11.10.0-rc.1")
        XCTAssertNil(PackageManagerSupplyChainCheck.versionToken(
            from: "/Users/me/.pyenv/shims/pip: line 8: /opt/homebrew/opt/pyenv/bin/pyenv: No such file or directory"
        ))
    }
}
