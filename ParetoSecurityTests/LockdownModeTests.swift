//
//  LockdownModeTests.swift
//  ParetoSecurityTests
//

@testable import Pareto_Security
import XCTest

class LockdownModeTests: XCTestCase {
    private var previousDefaults: [(key: String, value: Any?)] = []

    override func setUp() {
        super.setUp()
        let check = LockdownModeCheck()
        let keys = [check.EnabledKey, check.PassesKey, check.TimestampKey, check.CachedDetailsKey]
        previousDefaults = keys.map { (key: $0, value: UserDefaults.standard.object(forKey: $0)) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        for (key, value) in previousDefaults {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        super.tearDown()
    }

    func testEnabledCheckReflectsLockdownModeState() {
        for enabled in [false, true] {
            let check = LockdownModeCheck(isLockdownModeEnabled: { enabled })
            check.configure()
            check.isActive = true

            XCTAssertEqual(check.run(), enabled)
            XCTAssertEqual(check.checkPassed, enabled)
            XCTAssertEqual(check.details, "Lockdown Mode is \(enabled ? "enabled" : "disabled") on this Mac.")
        }
    }

    func testCheckIsDisabledByDefault() {
        let check = LockdownModeCheck(isLockdownModeEnabled: {
            XCTFail("The disabled check should not read Lockdown Mode state")
            return false
        })
        check.configure()

        XCTAssertFalse(check.isActive)
        XCTAssertFalse(check.isRunnable)
        XCTAssertFalse(check.run())
    }

    func testReadsSystemStateFromBackgroundThread() {
        let finished = expectation(description: "Read WebKit's default Lockdown Mode state")
        DispatchQueue.global().async {
            _ = LockdownModeCheck().checkPasses()
            finished.fulfill()
        }

        wait(for: [finished], timeout: 10)
    }
}
