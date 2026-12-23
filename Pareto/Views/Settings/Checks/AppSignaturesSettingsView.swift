//
//  AppSignaturesSettingsView.swift
//  Pareto Security
//
//  Created by Janez Troha on 21/12/2026.
//

import AppKit
import Defaults
import Foundation
import SwiftUI

@MainActor
final class AppSignaturesViewModel: ObservableObject {
    struct App: Identifiable, Equatable {
        let url: URL
        let status: AppSignaturesCheck.SignatureStatus

        var id: String {
            url.path
        }
    }

    @Published var apps: [App] = []
    @Published var isLoading = false
    @Published var showRerunNotice = false

    private let check: AppSignaturesCheck

    init(check: AppSignaturesCheck = .sharedInstance) {
        self.check = check
    }

    var needsReview: [App] {
        apps.filter { $0.status.failureReason != nil }
    }

    var trusted: [App] {
        apps.filter { $0.status == .trusted }
    }

    var allowedByUser: [App] {
        apps.filter { $0.status == .allowed }
    }

    var shims: [App] {
        apps.filter(\.status.isShim)
    }

    var notChecked: [App] {
        apps.filter { $0.status == .unreadable }
    }

    /// Shows the last scan when there is one; validating every app takes seconds.
    func load(rescan: Bool = false) async {
        if isLoading {
            return
        }
        isLoading = true
        let check = check
        let results = await Task.detached(priority: .userInitiated) {
            rescan ? check.scan() : check.lastScan ?? check.scan()
        }.value
        apps = results.map { App(url: $0.app, status: $0.status) }
        isLoading = false
    }

    func allow(_ app: App) async {
        var list = Defaults[.ignoredAppSignatures]
        if !AppSignaturesCheck.isAllowed(app.url, by: list) {
            list.append(app.url.path)
            Defaults[.ignoredAppSignatures] = list.sorted()
        }
        showRerunNotice = true
        await load()
    }

    func revoke(_ app: App) async {
        Defaults[.ignoredAppSignatures] = Defaults[.ignoredAppSignatures].filter {
            !AppSignaturesCheck.isAllowed(app.url, by: [$0])
        }
        showRerunNotice = true
        await load()
    }
}

struct AppSignaturesSettingsView: View {
    @StateObject private var model: AppSignaturesViewModel
    @State private var showTrusted: Bool
    @State private var showNotChecked = false
    @State private var showShims = false
    private let loadsOnAppear: Bool

    init(model: AppSignaturesViewModel? = nil, showTrusted: Bool = false) {
        _model = StateObject(wrappedValue: model ?? AppSignaturesViewModel())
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

            if model.isLoading, model.apps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking app signatures…").font(.caption).foregroundColor(.secondary)
                }
            } else {
                needsReviewSection
                if !model.allowedByUser.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Allowed by you")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                        ForEach(model.allowedByUser) { app in
                            AppSignatureRow(app: app) {
                                Button("Revoke") { Task { await model.revoke(app) } }
                                    .controlSize(.small)
                                    .help("Make this app need your review again")
                            }
                        }
                    }
                }
                group("Web apps and launchers (\(model.shims.count))", apps: model.shims, isExpanded: $showShims)
                group("Trusted signature (\(model.trusted.count))", apps: model.trusted, isExpanded: $showTrusted)
                group("Not checked (\(model.notChecked.count))", apps: model.notChecked, isExpanded: $showNotChecked)
            }

            Text("Apps from Apple, the App Store and identified developers have a trusted signature. "
                + "An app that is not signed, is signed without an Apple-issued certificate, or was changed "
                + "after signing needs your review: reinstall it from its developer or move it to the Trash, "
                + "then rerun checks. Allow an app only if you know where it comes from: it stays allowed "
                + "at that location even when it is replaced or updated. Web apps installed by a browser and launchers that only run "
                + "a trusted app's own code are listed, but do not fail the check.")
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
    }

    @ViewBuilder
    private func group(_ title: String, apps: [AppSignaturesViewModel.App], isExpanded: Binding<Bool>) -> some View {
        if !apps.isEmpty {
            DisclosureGroup(isExpanded: isExpanded) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(apps) { app in
                        AppSignatureRow(app: app) { EmptyView() }
                    }
                }
                .padding(.top, 6)
            } label: {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private var needsReviewSection: some View {
        if model.needsReview.isEmpty {
            Label("No apps need your review.", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundColor(.green)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Needs review (\(model.needsReview.count))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                ForEach(model.needsReview) { app in
                    AppSignatureRow(app: app) {
                        Button("Allow") { Task { await model.allow(app) } }
                            .controlSize(.small)
                            .help("Keep this app without failing the check")
                    }
                }
            }
        }
    }
}

private struct AppSignatureRow<Accessory: View>: View {
    let app: AppSignaturesViewModel.App
    @ViewBuilder let accessory: () -> Accessory

    private var name: String {
        let display = FileManager.default.displayName(atPath: app.url.path)
        return display.hasSuffix(".app") ? String(display.dropLast(4)) : display
    }

    private var displayPath: String {
        (app.url.path as NSString).abbreviatingWithTildeInPath
    }

    private var badge: String? {
        switch app.status {
        case .trusted, .allowed:
            nil
        case .shim(.webApp):
            "Web app"
        case .shim(.launcher):
            "Launcher"
        case .unreadable:
            "Unreadable"
        case .unsigned:
            "Not signed"
        case .untrusted:
            "Not Apple-issued"
        case .invalid:
            "Modified"
        }
    }

    private var badgeHelp: String {
        switch app.status {
        case .shim(.webApp):
            "Installed by a browser. It runs the loader of that browser, which has a trusted signature."
        case .shim(.launcher):
            "Generated around the executable of a trusted app. It holds no other code."
        case .unreadable:
            "Pareto Security could not read this app."
        default:
            app.status.failureReason ?? ""
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(displayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.url.path)
            }
            Spacer(minLength: 8)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15))
                    .cornerRadius(4)
                    .help(badgeHelp)
            }
            accessory()
            Button("Locate") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                .controlSize(.small)
                .help("Show this app in Finder")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(6)
    }
}

struct AppSignaturesSettingsView_Previews: PreviewProvider {
    static var previews: some View {
        AppSignaturesSettingsView()
    }
}
