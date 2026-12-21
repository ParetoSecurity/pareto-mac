//
//  AppSignatures.swift
//  Pareto Security
//
//  Created by Janez Troha on 18/12/2026.
//

import Foundation
import os.log
import Security

class AppSignaturesCheck: ParetoCheck {
    static let sharedInstance = AppSignaturesCheck()

    // MARK: - Signature status

    enum SignatureStatus: Equatable {
        /// Valid signature that chains to Apple (Apple, Mac App Store or Developer ID).
        case trusted
        /// No code signature at all.
        case unsigned
        /// Signed, but not with an Apple-issued certificate (ad-hoc or self-signed).
        case untrusted
        /// The signature does not match the app, e.g. it was modified after signing.
        case invalid(reason: String)
        /// A generated background app that only registers a URL scheme for a trusted-signed executable.
        case urlHandler
        /// The app could not be read, so nothing is known about its signature.
        case unreadable

        var failureReason: String? {
            switch self {
            case .trusted, .urlHandler, .unreadable:
                nil
            case .unsigned:
                "not signed"
            case .untrusted:
                "not signed with an Apple-issued certificate"
            case let .invalid(reason):
                "invalid signature (\(reason))"
            }
        }
    }

    typealias ScanResult = (app: URL, status: SignatureStatus)

    let searchDirectories: [URL]
    private let validator: (URL) -> SignatureStatus

    /// Results of the last scan, so that `details` does not validate every app again.
    private var lastResults: [ScanResult]?
    private let resultsLock = NSLock()

    init(
        searchDirectories: [URL] = AppSignaturesCheck.defaultSearchDirectories,
        validator: @escaping (URL) -> SignatureStatus = AppSignaturesCheck.signatureStatus
    ) {
        self.searchDirectories = searchDirectories
        self.validator = validator
    }

    static var defaultSearchDirectories: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
    }

    override var UUID: String {
        "e6e8217e-646c-4692-853f-19a3775b36d7"
    }

    override var TitleON: String {
        "Installed apps have trusted signatures"
    }

    override var TitleOFF: String {
        "Apps with untrusted signatures are installed"
    }

    override var showDetailsWhenPassing: Bool {
        true
    }

    override var details: String {
        // Validating every app takes seconds, so only `checkPasses()` scans.
        guard let results = lastScan else {
            return cachedDetails.isEmpty ? "- Not checked yet" : cachedDetails
        }
        let failures = Self.failures(in: results)
        if failures.isEmpty {
            return "- Verified \(results.count(where: { $0.status == .trusted })) app(s)"
        }
        return failures.map { "- \($0.app.lastPathComponent): \($0.reason)" }.joined(separator: "\n")
    }

    override func checkPasses() -> Bool {
        let failures = Self.failures(in: scan())
        for failure in failures {
            os_log(
                "Untrusted app %{public}s: %{public}s",
                log: Log.check,
                failure.app.path,
                failure.reason
            )
        }
        return failures.isEmpty
    }

    // MARK: - Scanning

    static func failures(in results: [ScanResult]) -> [(app: URL, reason: String)] {
        results.compactMap { result in
            guard let reason = result.status.failureReason else { return nil }
            return (app: result.app, reason: reason)
        }
    }

    func scan() -> [ScanResult] {
        let results = installedApps().map { (app: $0, status: validator($0)) }
        resultsLock.lock()
        lastResults = results
        resultsLock.unlock()
        return results
    }

    /// Results of the last scan in this session, nil before the check first ran.
    var lastScan: [ScanResult]? {
        resultsLock.lock()
        defer { resultsLock.unlock() }
        return lastResults
    }

    /// App bundles in the search directories and one level of subfolders
    /// (e.g. /Applications/Utilities or a vendor folder). Bundles nested
    /// inside another app are covered by that app's signature.
    func installedApps() -> [URL] {
        var apps: [URL] = []
        for directory in searchDirectories {
            for entry in Self.contents(of: directory) {
                if entry.pathExtension == "app" {
                    apps.append(entry)
                } else if Self.isDirectory(entry) {
                    apps.append(contentsOf: Self.contents(of: entry).filter { $0.pathExtension == "app" })
                }
            }
        }
        return apps.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private static func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    // MARK: - Signature validation

    /// Validates the signature against Apple's trust anchor. Resources are not
    /// re-hashed: that takes tens of seconds for large apps, while the
    /// signature, certificate chain and main executable are still verified.
    /// nil: the code could not be read.
    static func validity(of code: URL) -> OSStatus? {
        var staticCode: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(code as CFURL, [], &staticCode)
        guard created == errSecSuccess, let staticCode else {
            os_log("Cannot read %{public}s: %{public}d", log: Log.check, code.path, created)
            return nil
        }

        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess,
              let requirement
        else {
            return nil
        }

        return SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement)
    }

    static func signatureStatus(of app: URL) -> SignatureStatus {
        guard let status = validity(of: app) else {
            return .unreadable
        }
        switch status {
        case errSecSuccess:
            return .trusted
        case errSecCSUnsigned:
            return .unsigned
        case errSecCSReqFailed:
            return .untrusted
        case errSecCSStaticCodeNotFound, errSecCSInternalError, errSecCSResourcesNotFound:
            os_log("Cannot validate %{public}s: %{public}d", log: Log.check, app.path, status)
            return .unreadable
        case errSecCSInfoPlistFailed where isGeneratedURLHandler(app):
            return .urlHandler
        default:
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return .invalid(reason: message)
        }
    }

    // MARK: - Generated URL handlers

    /// Command-line tools register a URL scheme by generating a small app whose
    /// executable is their own signed binary. Its Info.plist is written on this
    /// Mac, so it cannot match the signature. Such an app is skipped only when
    /// it is a background-only URL handler and the executable it runs has a
    /// trusted signature of its own.
    static func isGeneratedURLHandler(_ app: URL) -> Bool {
        let contents = app.appendingPathComponent("Contents")
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any],
              declaresOnlyURLHandling(info),
              let executableName = info["CFBundleExecutable"] as? String,
              !executableName.isEmpty, !executableName.contains("/")
        else {
            return false
        }
        let executable = contents.appendingPathComponent("MacOS").appendingPathComponent(executableName)
        return validity(of: executable.resolvingSymlinksInPath()) == errSecSuccess
    }

    static func declaresOnlyURLHandling(_ info: [String: Any]) -> Bool {
        guard info["LSBackgroundOnly"] as? Bool == true,
              let urlTypes = info["CFBundleURLTypes"] as? [[String: Any]]
        else {
            return false
        }
        return urlTypes.contains { !(($0["CFBundleURLSchemes"] as? [String]) ?? []).isEmpty }
    }
}
