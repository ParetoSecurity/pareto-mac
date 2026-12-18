//
//  IgnoredFirewallAppsSettingsView.swift
//  Pareto Security
//
//  Created by ArchitektApx on 06/11/2026.
//

import AppKit
import Defaults
import Foundation
import SwiftUI

@MainActor
final class IgnoredFirewallAppsViewModel: ObservableObject {
    @Published var exceptions: [FirewallExceptionsCheck.Exception] = []
    @Published var isLoading = false
    @Published var loadFailed = false
    @Published var showRerunNotice = false

    var needsReview: [FirewallExceptionsCheck.Exception] {
        exceptions.filter { $0.trust == nil }
    }

    var allowedByUser: [FirewallExceptionsCheck.Exception] {
        exceptions.filter { $0.trust == .user }
    }

    var trustedAutomatically: [FirewallExceptionsCheck.Exception] {
        exceptions.filter { $0.trust == .apple || $0.trust == .appStore }
    }

    var stalePaths: [String] {
        needsReview.flatMap(\.stalePaths)
    }

    var notInstalled: [FirewallExceptionsCheck.Exception] {
        exceptions.filter { $0.trust == .notInstalled }
    }

    func load() async {
        if isLoading {
            return
        }
        isLoading = true
        let result = await Task.detached(priority: .userInitiated) {
            FirewallExceptionsCheck().evaluate()
        }.value
        exceptions = result ?? []
        loadFailed = result == nil
        isLoading = false
    }

    func allow(_ exception: FirewallExceptionsCheck.Exception) async {
        var list = Defaults[.ignoredFirewallApps]
        if !list.contains(exception.bundle) {
            list.append(exception.bundle)
            Defaults[.ignoredFirewallApps] = list.sorted()
        }
        showRerunNotice = true
        await load()
    }

    func revoke(_ exception: FirewallExceptionsCheck.Exception) async {
        Defaults[.ignoredFirewallApps] = Defaults[.ignoredFirewallApps].filter { entry in
            !exception.paths.contains { FirewallExceptionsCheck.isCovered($0, by: [entry]) }
        }
        showRerunNotice = true
        await load()
    }
}

struct IgnoredFirewallAppsSettingsView: View {
    @StateObject private var model: IgnoredFirewallAppsViewModel
    @State private var showTrusted: Bool
    @State private var showNotInstalled = false
    private let loadsOnAppear: Bool

    init(model: IgnoredFirewallAppsViewModel? = nil, showTrusted: Bool = false) {
        _model = StateObject(wrappedValue: model ?? IgnoredFirewallAppsViewModel())
        _showTrusted = State(initialValue: showTrusted)
        loadsOnAppear = model == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.showRerunNotice {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundColor(.orange)
                    Text("Allowed apps updated. Rerun checks to refresh the report.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Dismiss") { model.showRerunNotice = false }.buttonStyle(.link)
                }
                .padding(8)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
            }

            if model.isLoading, model.exceptions.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading firewall settings…").font(.caption).foregroundColor(.secondary)
                }
            } else if model.loadFailed {
                Label("Could not read the firewall app list.", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                needsReviewSection
                if !model.allowedByUser.isEmpty {
                    section(title: "Allowed by you") {
                        ForEach(model.allowedByUser) { exception in
                            FirewallAppRow(exception: exception) {
                                Button("Revoke") { Task { await model.revoke(exception) } }
                                    .controlSize(.small)
                                    .help("Make this app need your review again")
                            }
                        }
                    }
                }
                if !model.trustedAutomatically.isEmpty {
                    DisclosureGroup(isExpanded: $showTrusted) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.trustedAutomatically) { exception in
                                FirewallAppRow(exception: exception) {
                                    Badge(label: exception.trust == .apple ? "Apple" : "App Store")
                                }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("Trusted automatically (\(model.trustedAutomatically.count))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
                if !model.notInstalled.isEmpty {
                    DisclosureGroup(isExpanded: $showNotInstalled) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.notInstalled) { exception in
                                FirewallAppRow(exception: exception) {
                                    Badge(label: "Not installed")
                                        .help(FirewallExceptionsCheck.isBundleIdentifier(exception.bundle)
                                            ? "Named by bundle identifier, and no app with it is installed"
                                            : "A part of macOS that is no longer on disk, where no other app can be placed")
                                }
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("Not installed (\(model.notInstalled.count))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Text("Apple's own apps and App Store apps are trusted automatically. Script interpreters such as "
                + "Python or Ruby always need your review. A stale entry points at a path that no longer exists, "
                + "such as an uninstalled app or the helper of an older version of an app. Entries left over "
                + "from older versions of macOS that name an app that is not installed, and entries for parts "
                + "of macOS that are no longer on disk, don't fail the check. "
                + "To take an app off the firewall list, use System Settings > Network > Firewall > Options.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            if loadsOnAppear {
                await model.load()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .runChecksFinished)) { _ in
            Task { await model.load() }
        }
        // Pick up apps removed in System Settings as soon as the user comes back.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.load() }
        }
    }

    @ViewBuilder
    private var needsReviewSection: some View {
        if model.needsReview.isEmpty {
            Label("No apps need your review.", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundColor(.green)
        } else {
            if !model.stalePaths.isEmpty {
                StaleEntriesGuide(paths: model.stalePaths)
            }
            section(title: "Needs review (\(model.needsReview.count))") {
                ForEach(model.needsReview) { exception in
                    FirewallAppRow(exception: exception) {
                        HStack(spacing: 6) {
                            if !exception.stalePaths.isEmpty {
                                Badge(label: "Stale entry")
                                    .help("No longer on disk:\n" + exception.stalePaths.joined(separator: "\n"))
                            }
                            Button("Allow") { Task { await model.allow(exception) } }
                                .controlSize(.small)
                                .help("Keep accepting incoming connections for this app without failing the check")
                        }
                    }
                }
            }
        }
    }

    private func section(
        title: String,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
            content()
        }
    }
}

private struct FirewallAppRow<Accessory: View>: View {
    let exception: FirewallExceptionsCheck.Exception
    @ViewBuilder let accessory: () -> Accessory

    private var name: String {
        let display = FileManager.default.displayName(atPath: exception.bundle)
        return display.hasSuffix(".app") ? String(display.dropLast(4)) : display
    }

    private var helperNote: String? {
        let helpers = FirewallExceptionsCheck.helpers(of: exception).count
        guard helpers > 0 else { return nil }
        if helpers == exception.paths.count {
            return helpers == 1 ? "through a helper" : "through \(helpers) helpers"
        }
        return helpers == 1 ? "and 1 helper" : "and \(helpers) helpers"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: exception.bundle))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 13, weight: .medium))
                    if let helperNote {
                        Text(helperNote).font(.caption2).foregroundColor(.secondary)
                    }
                }
                Text(FirewallExceptionsCheck.displayPath(of: exception))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(exception.paths.joined(separator: "\n"))
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.selectFile(exception.bundle, inFileViewerRootedAtPath: "")
            }
        }
    }
}

/// Explains stale entries and how to clear them, since Pareto never changes firewall settings itself.
private struct StaleEntriesGuide: View {
    let paths: [String]
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(paths.count == 1 ? "1 stale entry" : "\(paths.count) stale entries")
                    .font(.system(size: 12, weight: .semibold))
                Text("A stale entry lets in an app at a path that no longer exists, usually an app you uninstalled "
                    + "or a helper left behind when an app updated. Nothing uses it now, but whatever is installed "
                    + "at that path later would be let in without asking.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("To clear it:").font(.caption.weight(.medium))
                VStack(alignment: .leading, spacing: 3) {
                    Text("1. Open System Settings > Network > Firewall > Options…, select the entry and click −.")
                    Text("2. If it is not listed there, copy the Terminal commands below and run them.")
                    Text("3. If it belongs to an app you still use and trust, click Allow instead.")
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(copied ? "Copied" : "Copy Terminal Commands") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            FirewallExceptionsCheck.removeCommands(for: paths), forType: .string
                        )
                        copied = true
                    }
                    .controlSize(.small)
                    .help(FirewallExceptionsCheck.removeCommands(for: paths))
                    Text("Then rerun checks.").foregroundColor(.secondary)
                }
            }
            .font(.caption)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
        .onChange(of: paths) { _ in copied = false }
    }
}

private struct Badge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.15))
            .cornerRadius(4)
    }
}

struct IgnoredFirewallAppsSettingsView_Previews: PreviewProvider {
    static var previews: some View {
        IgnoredFirewallAppsSettingsView()
    }
}
