//
//  AppShims.swift
//  Pareto Security
//
//  Created by Janez Troha on 23/12/2026.
//

import AppKit
import CryptoKit
import Foundation

/// Shims are generated on this Mac around code that another, trusted-signed
/// app ships, so they cannot carry an Apple-trusted signature of their own.
/// A bundle counts as a shim only when it holds nothing that can run besides
/// that code; everything else is a full app and has to be signed.
extension AppSignaturesCheck {
    enum ShimKind: Equatable {
        /// Web app installed by a Chromium-based browser, running the browser's own loader.
        case webApp
        /// Bundle whose executable has a trusted signature of its own, e.g. a URL handler of a command-line tool.
        case launcher
    }

    static func shimKind(
        of app: URL,
        browser: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        isTrusted: (URL) -> Bool = { AppSignaturesCheck.validityOutsideBundle(of: $0) == errSecSuccess }
    ) -> ShimKind? {
        let contents = app.appendingPathComponent("Contents")
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any],
              let executableName = info["CFBundleExecutable"] as? String,
              !executableName.isEmpty, !executableName.contains("/"), !executableName.hasPrefix("."),
              holdsOnlyShimFiles(app, executableName: executableName)
        else {
            return nil
        }
        let executable = contents.appendingPathComponent("MacOS").appendingPathComponent(executableName)
        let environment = info["LSEnvironment"] as? [String: String]

        if let browserID = info["CrBundleIdentifier"] as? String, info["CrAppModeShortcutID"] != nil {
            // Chromium sets this one variable in every web app it generates.
            guard info["LSEnvironment"] == nil || environment == ["MallocNanoZone": "0"],
                  let browserApp = browser(browserID), isTrusted(browserApp),
                  loaderMatches(executable, anyOf: browserLoaders(in: browserApp).filter(isTrusted))
            else {
                return nil
            }
            return .webApp
        }

        guard info["LSEnvironment"] == nil, isTrusted(executable) else {
            return nil
        }
        return .launcher
    }

    // MARK: - Bundle contents

    /// True when the bundle holds only its executable, Info.plist, icons,
    /// localized strings and signature files.
    static func holdsOnlyShimFiles(_ app: URL, executableName: String) -> Bool {
        guard let enumerator = FileManager.default.enumerator(atPath: app.path) else {
            return false
        }
        let fixed: Set = [
            "Contents", "Contents/Info.plist", "Contents/PkgInfo", "Contents/MacOS",
            "Contents/MacOS/\(executableName)", "Contents/Resources",
            "Contents/_CodeSignature", "Contents/_CodeSignature/CodeResources",
        ]
        let executable = "Contents/MacOS/\(executableName)"
        var count = 0
        for case let path as String in enumerator {
            count += 1
            if count > 64 {
                return false
            }
            // A symlink could point at a folder of scripts; only the executable may be one.
            let type = enumerator.fileAttributes?[.type] as? FileAttributeType
            guard type == .typeRegular || type == .typeDirectory || (type == .typeSymbolicLink && path == executable)
            else {
                return false
            }
            if fixed.contains(path) {
                continue
            }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, parts[0] == "Contents", parts[1] == "Resources" else {
                return false
            }
            let isIcon = parts.count == 3 && parts[2].hasSuffix(".icns")
            let isLanguage = parts.count == 3 && parts[2].hasSuffix(".lproj")
            let isStrings = parts.count == 4 && parts[2].hasSuffix(".lproj") && parts[3].hasSuffix(".strings")
            guard isIcon || isLanguage || isStrings else {
                return false
            }
        }
        return count > 0
    }

    // MARK: - Executables inside a bundle

    private static let maxExecutableCopySize = 1024 * 1024 * 1024

    /// Validates a file by its own signature. A file inside a bundle is
    /// otherwise validated as that bundle, so it is cloned to a temporary
    /// folder first. nil: the file could not be read.
    static func validityOutsideBundle(of file: URL) -> OSStatus? {
        let resolved = file.resolvingSymlinksInPath()
        guard resolved.path.contains(".app/") else {
            return validity(of: resolved)
        }
        let fileManager = FileManager.default
        guard let size = (try? resolved.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size <= maxExecutableCopySize
        else {
            return nil
        }
        let folder = fileManager.temporaryDirectory.appendingPathComponent("pareto-\(Foundation.UUID().uuidString)")
        defer { try? fileManager.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(resolved.lastPathComponent)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try fileManager.copyItem(at: resolved, to: copy)
        } catch {
            return nil
        }
        return validity(of: copy)
    }

    // MARK: - Browser loaders

    /// The web app loaders a Chromium-based browser ships, one per installed version.
    static func browserLoaders(in browser: URL) -> [URL] {
        let fileManager = FileManager.default
        let frameworks = browser.appendingPathComponent("Contents/Frameworks")
        var loaders: [URL] = []
        for framework in (try? fileManager.contentsOfDirectory(atPath: frameworks.path)) ?? []
            where framework.hasSuffix(".framework")
        {
            let versions = frameworks.appendingPathComponent(framework).appendingPathComponent("Versions")
            for version in (try? fileManager.contentsOfDirectory(atPath: versions.path)) ?? [] {
                let loader = versions.appendingPathComponent(version).appendingPathComponent("Helpers/app_mode_loader")
                if fileManager.fileExists(atPath: loader.path) {
                    loaders.append(loader)
                }
            }
        }
        return loaders
    }

    /// The browser re-signs its loader ad hoc for each web app, so the files
    /// differ only in the signature. True when the rest is identical for every
    /// architecture in `executable`.
    static func loaderMatches(_ executable: URL, anyOf loaders: [URL]) -> Bool {
        guard let digests = unsignedDigests(of: executable), !digests.isEmpty else {
            return false
        }
        let known = loaders.compactMap { unsignedDigests(of: $0) }
        return digests.allSatisfy { cpu, digest in known.contains { $0[cpu] == digest } }
    }

    // MARK: - Mach-O

    private static let maxLoaderSize = 32 * 1024 * 1024

    /// SHA-256 per architecture of a Mach-O file up to its code signature, with the
    /// header fields that depend on the size of the signature zeroed.
    /// nil: not a signed 64-bit Mach-O.
    static func unsignedDigests(of file: URL) -> [UInt64: Data]? {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxLoaderSize,
              let data = try? Data(contentsOf: file), data.count >= 8
        else {
            return nil
        }
        var slices: [Data] = [data]
        if uint32(data, 0, bigEndian: true) == 0xCAFE_BABE {
            let count = Int(uint32(data, 4, bigEndian: true))
            guard count > 0, count <= 8, data.count >= 8 + count * 20 else {
                return nil
            }
            slices = []
            for index in 0 ..< count {
                let offset = Int(uint32(data, 8 + index * 20 + 8, bigEndian: true))
                let length = Int(uint32(data, 8 + index * 20 + 12, bigEndian: true))
                guard length > 0, offset <= data.count, length <= data.count - offset else {
                    return nil
                }
                slices.append(data.subdata(in: offset ..< offset + length))
            }
        }
        var digests: [UInt64: Data] = [:]
        for slice in slices {
            guard let (cpu, digest) = unsignedDigest(ofSlice: slice), digests[cpu] == nil else {
                return nil
            }
            digests[cpu] = digest
        }
        return digests
    }

    private static func unsignedDigest(ofSlice slice: Data) -> (UInt64, Data)? {
        let headerSize = 32
        let codeSignature: UInt32 = 0x1D
        let segment64: UInt32 = 0x19
        var data = slice
        guard data.count >= headerSize, uint32(data, 0) == 0xFEED_FACF else {
            return nil
        }
        // arm64 and arm64e share a CPU type and differ in the subtype
        let cpu = UInt64(uint32(data, 4)) << 32 | UInt64(uint32(data, 8))
        let commandCount = Int(uint32(data, 16))
        var offset = headerSize
        var signatureOffset: Int?
        for _ in 0 ..< commandCount {
            guard offset + 8 <= data.count else {
                return nil
            }
            let command = uint32(data, offset)
            let size = Int(uint32(data, offset + 4))
            guard size >= 8, size <= data.count - offset else {
                return nil
            }
            if command == codeSignature, size >= 16 {
                signatureOffset = Int(uint32(data, offset + 8))
                zero(&data, offset + 12, count: 4)
            } else if command == segment64, size >= 72,
                      data.subdata(in: offset + 8 ..< offset + 24).starts(with: Array("__LINKEDIT".utf8))
            {
                zero(&data, offset + 32, count: 8)
                zero(&data, offset + 48, count: 8)
            }
            offset += size
        }
        guard let signatureOffset, signatureOffset >= offset, signatureOffset <= data.count else {
            return nil
        }
        return (cpu, Data(SHA256.hash(data: data.prefix(signatureOffset))))
    }

    private static func uint32(_ data: Data, _ offset: Int, bigEndian: Bool = false) -> UInt32 {
        let start = data.startIndex + offset
        let value = data[start ..< start + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return bigEndian ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
    }

    private static func zero(_ data: inout Data, _ offset: Int, count: Int) {
        let start = data.startIndex + offset
        data.replaceSubrange(start ..< start + count, with: Data(count: count))
    }
}
