//
//  HomebrewPrefix.swift
//  Pareto Security
//

import Foundation

/// Finds custom Homebrew prefixes without trusting arbitrary PATH entries.
enum HomebrewPrefix {
    private static func canonicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func customPrefixes(homeDirectory: URL, environment: [String: String], searchDirectories: [String] = []) -> [String] {
        guard let home = canonicalPath(homeDirectory.path) else { return [] }
        var candidates = [homeDirectory.appendingPathComponent(".brew").path]

        if let configured = environment["HOMEBREW_PREFIX"] {
            candidates.append(configured)
        }
        for directory in searchDirectories
            where (directory as NSString).isAbsolutePath && (directory as NSString).lastPathComponent == "bin"
        {
            if let bin = canonicalPath(directory) {
                candidates.append((bin as NSString).deletingLastPathComponent)
            }
        }
        var seen = Set<String>()
        return candidates.compactMap { candidate in
            guard (candidate as NSString).isAbsolutePath, let prefix = canonicalPath(candidate) else { return nil }
            // A sandboxed command must not gain read access to the whole home.
            guard prefix != home, !home.hasPrefix(prefix == "/" ? "/" : prefix + "/") else { return nil }
            let brew = (prefix as NSString).appendingPathComponent("bin/brew")
            guard let resolvedBrew = canonicalPath(brew), FileManager.default.isExecutableFile(atPath: brew),
                  resolvedBrew.hasPrefix(prefix + "/"),
                  seen.insert(prefix).inserted else { return nil }
            return prefix
        }
    }
}
