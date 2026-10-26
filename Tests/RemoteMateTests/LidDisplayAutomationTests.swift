import XCTest
@testable import RemoteMate

final class LidDisplayAutomationTests: XCTestCase {
    private struct Session {
        var automation = RemoteDisplayAutomation()
        var lid: LidState = .open
        var external = false
        var power = true
        var onlyWhenClosed = true
        var skipExternal = true
        var included = true
        var remoteMode = false
        var active = false
        var rebuilding = false

        mutating func begin() {
            _ = update() // AppController subscribes before entering remote mode.
            remoteMode = true
            let action = automation.prepareForRemoteMode(
                powerAllowsDisplay: power, skipDisplay: external && skipExternal,
                isActive: active, isRebuilding: rebuilding,
                onlyWhenLidClosed: onlyWhenClosed, lidState: lid
            )
            perform(action)
        }

        @discardableResult
        mutating func update(lidOnlyChange: Bool = false) -> RemoteDisplayAutomation.Action {
            let action = automation.environmentChanged(
                hasExternal: external, remoteModeOn: remoteMode, includeDisplay: included,
                skipIfExternal: skipExternal, isActive: active, isRebuilding: rebuilding,
                powerAllowsDisplay: power, onlyWhenLidClosed: onlyWhenClosed, lidState: lid,
                lidOnlyChange: lidOnlyChange
            )
            perform(action)
            return action
        }

        private mutating func perform(_ action: RemoteDisplayAutomation.Action) {
            switch action {
            case .none: break
            case .start:
                active = true
                automation.cancelPendingStart() // Same callback as a successful display creation.
            case .stop:
                active = false
                rebuilding = false
            }
        }
    }

    func testEnteringModeOnlyRequiresConfirmedClosedLidForNewScreens() {
        for lid in [LidState.open, .closed, .unknown, .unavailable] {
            for alreadyActive in [false, true] {
                var session = Session(lid: lid, active: alreadyActive)
                session.begin()
                XCTAssertEqual(session.active, alreadyActive || lid == .closed || lid == .unavailable)
                XCTAssertEqual(session.automation.isWaitingForLid,
                               !alreadyActive && (lid == .open || lid == .unknown))
            }
        }
    }

    func testRepeatedCloseOpenCyclesCreateAndRemoveDisplay() {
        var session = Session()
        session.begin()
        for _ in 0..<3 {
            session.lid = .closed
            XCTAssertEqual(session.update(), .start)
            XCTAssertEqual(session.update(), .none)
            session.lid = .open
            XCTAssertEqual(session.update(), .stop)
            XCTAssertEqual(session.update(), .none)
            XCTAssertTrue(session.automation.isWaitingForLid)
        }
    }

    func testOpenLidBlocksPowerRecoveryAndExternalDisconnectInEitherOrder() {
        for powerFirst in [false, true] {
            var session = Session(external: true, power: false)
            session.begin()
            if powerFirst { session.power = true } else { session.external = false }
            XCTAssertEqual(session.update(), .none)
            session.power = true
            session.external = false
            XCTAssertEqual(session.update(), .none)
            XCTAssertFalse(session.active)
            session.lid = .closed
            XCTAssertEqual(session.update(), .start)
        }
    }

    func testClosePowerRecoveryAndUnplugOnlyStartAfterAllConditionsAllow() {
        // All six event orders represent docking/undocking while closing the lid.
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var session = Session(external: true, power: false)
            session.begin()
            for (index, event) in order.enumerated() {
                switch event {
                case 0: session.lid = .closed
                case 1: session.power = true
                default: session.external = false
                }
                XCTAssertEqual(session.update(), index == 2 ? .start : .none, "Event order: \(order)")
                XCTAssertEqual(session.active, index == 2)
            }
        }
    }

    func testOpeningWhileWaitingForPowerDefersCreationUntilBothConditionsAllow() {
        var session = Session(power: false)
        session.begin()
        session.lid = .closed
        XCTAssertEqual(session.update(), .none)
        XCTAssertEqual(session.automation.powerWaitReason, .pendingCreation)
        session.lid = .open
        XCTAssertEqual(session.update(), .none)
        XCTAssertFalse(session.active)
        XCTAssertTrue(session.automation.isWaitingForPower || session.automation.isWaitingForLid)
        session.power = true
        XCTAssertEqual(session.update(), .none)
        XCTAssertTrue(session.automation.isWaitingForLid)
        session.lid = .closed
        XCTAssertEqual(session.update(), .start)
    }

    func testOpeningDuringRebuildCancelsItUntilNextClose() {
        var session = Session(lid: .closed)
        session.begin()
        session.active = false
        session.rebuilding = true
        session.lid = .open
        XCTAssertEqual(session.update(), .stop)
        XCTAssertFalse(session.rebuilding)
        session.lid = .closed
        XCTAssertEqual(session.update(), .start)
    }

    func testUnknownLidKeepsExistingDisplayUntilConfirmedOpening() {
        var session = Session(lid: .closed)
        session.begin()
        session.lid = .unknown
        XCTAssertEqual(session.update(lidOnlyChange: true), .none)
        session.lid = .closed
        XCTAssertEqual(session.update(lidOnlyChange: true), .none)
        XCTAssertTrue(session.active)
        session.lid = .open
        XCTAssertEqual(session.update(), .stop)
    }

    func testExitingModeOrExcludingDisplayCancelsLidResume() {
        for exclude in [false, true] {
            var session = Session()
            session.begin()
            if exclude { session.included = false } else { session.remoteMode = false }
            session.automation.cancelPendingStart()
            session.lid = .closed
            XCTAssertEqual(session.update(), .none)
            XCTAssertFalse(session.automation.isWaitingForLid)
        }
    }

    func testOptionOffPreservesDisplayAcrossLidChanges() {
        var session = Session(onlyWhenClosed: false)
        session.begin()
        XCTAssertTrue(session.active)
        for lid in [LidState.closed, .open, .unknown, .unavailable] {
            session.lid = lid
            XCTAssertEqual(session.update(), .none)
            XCTAssertTrue(session.active)
        }
    }

    func testOptionOffLidEventsDoNotPauseManuallyStartedDisplayOnBattery() {
        var session = Session(power: false, onlyWhenClosed: false)
        session.begin()
        session.active = true
        session.automation.cancelPendingStart()
        for lid in [LidState.closed, .open, .unknown, .closed] {
            session.lid = lid
            XCTAssertEqual(session.update(lidOnlyChange: true), .none)
            XCTAssertTrue(session.active)
            XCTAssertFalse(session.automation.isWaitingForPower)
        }
        // Enabling the option must not mistake that last close for a new event.
        session.onlyWhenClosed = true
        session.power = true
        session.active = false
        XCTAssertEqual(session.update(), .none)
    }

    func testPreferencesDoNotInventCloseEventOrKeepOldLidWait() {
        var session = Session(lid: .closed, onlyWhenClosed: false)
        session.begin()
        session.active = false // Manual shutdown clears pending creation.
        session.onlyWhenClosed = true
        session.automation.preferencesChanged(includeDisplay: true, skipIfExternal: true, onlyWhenLidClosed: true)
        XCTAssertEqual(session.update(), .none)
        session.lid = .open
        session.update()
        XCTAssertTrue(session.automation.isWaitingForLid)
        session.onlyWhenClosed = false
        session.automation.preferencesChanged(includeDisplay: true, skipIfExternal: true, onlyWhenLidClosed: false)
        XCTAssertFalse(session.automation.isWaitingForLid)
        session.lid = .closed
        XCTAssertEqual(session.update(), .none)
    }

    func testOpenLidKeepsDisplayOnlyModeReadyAndUnknownKeepsItWaiting() {
        for lid in [LidState.open, .unknown] {
            var session = Session(lid: lid)
            session.begin()
            let satisfied = RemoteDisplayAutomation.isRequirementSatisfied(
                hasExternal: false, skipIfExternal: true, isActive: false, isRebuilding: false,
                onlyWhenLidClosed: true, lidState: lid
            )
            let status = RemoteModeStatus(otherParts: [], displaySatisfied: satisfied,
                                          displayPaused: session.automation.isWaitingForLid)
            XCTAssertEqual(status.state(remoteModeOn: true), lid == .open ? .on : .paused)
            XCTAssertFalse(status.shouldExit(hadOtherEnabled: false))
        }
    }
}
