import XCTest
@testable import RemoteMate

@MainActor
final class DisplayPreferencesTests: XCTestCase {
    func testNewAndExistingDisplayPreferencesDoNotOptIntoLidAutomation() {
        for includeDisplay in [nil, false, true] as [Bool?] {
            let suite = "RemoteMateTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            if let includeDisplay {
                defaults.set(includeDisplay, forKey: Preferences.Keys.includeDisplay)
            }
            Preferences.registerDefaults(in: defaults)
            let prefs = Preferences(defaults: defaults)
            XCTAssertEqual(prefs.includeDisplay, includeDisplay ?? true)
            XCTAssertFalse(prefs.onlyDisplayWhenLidClosed)
        }
    }

    func testLidAutomationChoicePersistsWhenDisplayIsExcludedAndCanBeDisabled() {
        let suite = "RemoteMateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        Preferences.registerDefaults(in: defaults)
        let prefs = Preferences(defaults: defaults)
        prefs.onlyDisplayWhenLidClosed = true
        prefs.includeDisplay = false
        Preferences.registerDefaults(in: defaults)
        let reloaded = Preferences(defaults: defaults)
        XCTAssertFalse(reloaded.includeDisplay)
        XCTAssertTrue(reloaded.onlyDisplayWhenLidClosed)
        reloaded.onlyDisplayWhenLidClosed = false
        XCTAssertFalse(Preferences(defaults: defaults).onlyDisplayWhenLidClosed)
    }
}
