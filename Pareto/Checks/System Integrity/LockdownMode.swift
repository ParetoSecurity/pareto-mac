//
//  LockdownMode.swift
//  Pareto Security
//

import Foundation
import WebKit

class LockdownModeCheck: ParetoCheck {
    static let sharedInstance = LockdownModeCheck()

    private let isLockdownModeEnabled: () -> Bool

    init(isLockdownModeEnabled: @escaping () -> Bool = { LockdownModeCheck.systemLockdownModeEnabled() }) {
        self.isLockdownModeEnabled = isLockdownModeEnabled
    }

    override var UUID: String {
        "1ae3bf75-4bab-4d7b-aab4-57e98806fae9"
    }

    override var TitleON: String {
        "Lockdown Mode is on"
    }

    override var TitleOFF: String {
        "Lockdown Mode is off"
    }

    override var showDetailsWhenPassing: Bool {
        true
    }

    override var details: String {
        checkPassed ? "Lockdown Mode is enabled on this Mac." : "Lockdown Mode is disabled on this Mac."
    }

    override var help: String? {
        "Lockdown Mode is optional protection for people at risk of targeted attacks. To enable it, open System Settings > Privacy & Security > Lockdown Mode and restart your Mac."
    }

    override func configure() {
        UserDefaults.standard.register(defaults: [
            EnabledKey: false,
            PassesKey: false,
            TimestampKey: 0,
        ])
    }

    override func checkPasses() -> Bool {
        isLockdownModeEnabled()
    }

    private static func systemLockdownModeEnabled() -> Bool {
        // WebKit's default preference reflects the device setting. WebKit is
        // main-actor isolated, while Pareto normally runs checks off-main.
        if Thread.isMainThread {
            return WKWebpagePreferences().isLockdownModeEnabled
        }
        return DispatchQueue.main.sync {
            WKWebpagePreferences().isLockdownModeEnabled
        }
    }
}
