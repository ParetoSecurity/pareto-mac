import Foundation
import IOKit

class USBAccessoryApprovalCheck: ParetoCheck {
    static let sharedInstance = USBAccessoryApprovalCheck()

    struct Profile: Equatable {
        let value: Int?
        let description: String?
    }

    private enum Result {
        case alwaysAsk
        case other(String)
        case unknown
        case managedBypass
    }

    private let profileProvider: () -> [Profile]
    private let supportedDevice: () -> Bool
    private let managedBypass: () -> Bool
    private var result: Result = .unknown

    init(
        profileProvider: @escaping () -> [Profile] = USBAccessoryApprovalCheck.readProfiles,
        supportedDevice: @escaping () -> Bool = USBAccessoryApprovalCheck.isSupportedDevice,
        managedBypass: @escaping () -> Bool = USBAccessoryApprovalCheck.hasManagedBypass
    ) {
        self.profileProvider = profileProvider
        self.supportedDevice = supportedDevice
        self.managedBypass = managedBypass
    }

    override var UUID: String {
        "381a59e9-63b2-4544-8c19-ba849a2de6a6"
    }

    override var TitleON: String {
        "Accessory connections are set to Always ask"
    }

    override var TitleOFF: String {
        "Accessory connections are not set to Always ask"
    }

    override var Title: String {
        hasError ? "Accessory approval could not be verified" : super.Title
    }

    override var isInstalled: Bool {
        supportedDevice()
    }

    override var isRunnable: Bool {
        isActive && isInstalled
    }

    override var showInMenu: Bool {
        isRunnable
    }

    override var details: String {
        switch result {
        case .alwaysAsk:
            "Allow accessories to connect: Always ask"
        case let .other(description):
            "Allow accessories to connect: \(description)"
        case .unknown:
            "Could not determine the Allow accessories to connect setting"
        case .managedBypass:
            "A managed policy may allow accessories without approval"
        }
    }

    override var infoURL: URL {
        URL(string: "https://support.apple.com/en-us/102282")!
    }

    override func configure() {
        UserDefaults.standard.register(defaults: [
            EnabledKey: false,
            PassesKey: false,
            TimestampKey: 0,
        ])
    }

    override func checkPasses() -> Bool {
        hasError = false
        if managedBypass() {
            result = .managedBypass
            hasError = true
            return false
        }
        let profiles = profileProvider()
        guard let first = profiles.first,
              let value = first.value,
              let description = first.description,
              profiles.allSatisfy({ $0.value == value && $0.description == description })
        else {
            result = .unknown
            hasError = true
            return false
        }

        switch (value, description) {
        case (1, "Ask Every Time"):
            result = .alwaysAsk
            return true
        case (2, "Ask for New Accessories"),
             (3, "Allow Automatically When Unlocked"),
             (4, "Always Allow"):
            result = .other(description)
            return false
        default:
            result = .unknown
            hasError = true
            return false
        }
    }

    private static func readProfiles() -> [Profile] {
        var profiles: [Profile] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPortTransportState"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            let supervised = IORegistryEntryCreateCFProperty(service, "TRM_TransportSupervised" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            guard supervised?.boolValue == true else { continue }
            let value = IORegistryEntryCreateCFProperty(service, "TRM_Profile" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            let description = IORegistryEntryCreateCFProperty(service, "TRM_ProfileDescription" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String
            profiles.append(Profile(value: value?.intValue, description: description))
        }
        return profiles
    }

    private static func isSupportedDevice() -> Bool {
        guard #available(macOS 13, *) else { return false }

        let platform = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard platform != 0 else { return false }
        defer { IOObjectRelease(platform) }

        let compatible = IORegistryEntryCreateCFProperty(platform, "compatible" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data
        guard compatible?.range(of: Data("AppleARM".utf8)) != nil else { return false }

        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != 0 else { return false }
        IOObjectRelease(battery)
        return true
    }

    private static func hasManagedBypass() -> Bool {
        let settings = UserDefaults(suiteName: "com.apple.applicationaccess")
        return settings?.objectIsForced(forKey: "allowUSBRestrictedMode") == true
            && settings?.object(forKey: "allowUSBRestrictedMode") as? Bool == false
    }
}
