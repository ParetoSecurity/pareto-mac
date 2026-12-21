//
//  AppSignaturesSettingsView.swift
//  Pareto Security
//
//  Created by Janez Troha on 21/12/2026.
//

import AppKit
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
}

struct AppSignaturesSettingsView: View {
    @StateObject private var model: AppSignaturesViewModel
    @State private var showTrusted: Bool
    private let loadsOnAppear: Bool

    init(model: AppSignaturesViewModel? = nil, showTrusted: Bool = false) {
        _model = StateObject(wrappedValue: model ?? AppSignaturesViewModel())
        _showTrusted = State(initialValue: showTrusted)
        loadsOnAppear = model == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.isLoading, model.apps.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking app signatures…").font(.caption).foregroundColor(.secondary)
                }
            } else {
                needsReviewSection
                if !model.trusted.isEmpty {
                    DisclosureGroup(isExpanded: $showTrusted) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.trusted) { app in
                                AppSignatureRow(app: app)
                            }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("Trusted signature (\(model.trusted.count))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Text("Apps from Apple, the App Store and identified developers have a trusted signature. "
                + "An app that is not signed, is signed without an Apple-issued certificate, or was changed "
                + "after signing needs your review: reinstall it from its developer or move it to the Trash, "
                + "then rerun checks.")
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
                    AppSignatureRow(app: app)
                }
            }
        }
    }
}

private struct AppSignatureRow: View {
    let app: AppSignaturesViewModel.App

    private var name: String {
        let display = FileManager.default.displayName(atPath: app.url.path)
        return display.hasSuffix(".app") ? String(display.dropLast(4)) : display
    }

    private var displayPath: String {
        (app.url.path as NSString).abbreviatingWithTildeInPath
    }

    private var badge: String? {
        switch app.status {
        case .trusted, .unreadable:
            nil
        case .unsigned:
            "Not signed"
        case .untrusted:
            "Not Apple-issued"
        case .invalid:
            "Modified"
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
                    .help(app.status.failureReason ?? "")
            }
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
