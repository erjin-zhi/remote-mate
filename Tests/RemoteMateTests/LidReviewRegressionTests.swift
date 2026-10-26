import XCTest
@testable import RemoteMate

final class LidReviewRegressionTests: XCTestCase {
    private struct Session {
        var automation = RemoteDisplayAutomation()
        var lid: LidState = .open
        var external = false
        var power = true
        var onlyWhenClosed = true
        var remoteMode = false
        var active = false
        var rebuilding = false

        @discardableResult
        mutating func begin() -> RemoteDisplayAutomation.Action {
            _ = update() // Establish the same pre-session baseline as AppController.
            remoteMode = true
            let action = automation.prepareForRemoteMode(
                powerAllowsDisplay: power, skipDisplay: external,
                isActive: active, isRebuilding: rebuilding,
                onlyWhenLidClosed: onlyWhenClosed, lidState: lid
            )
            apply(action)
            return action
        }

        @discardableResult
        mutating func update(lidOnlyChange: Bool = false) -> RemoteDisplayAutomation.Action {
            let action = automation.environmentChanged(
                hasExternal: external, remoteModeOn: remoteMode, includeDisplay: true,
                skipIfExternal: true, isActive: active, isRebuilding: rebuilding,
                powerAllowsDisplay: power, onlyWhenLidClosed: onlyWhenClosed,
                lidState: lid, lidOnlyChange: lidOnlyChange
            )
            apply(action)
            return action
        }

        @discardableResult
        mutating func disableLidOption() -> RemoteDisplayAutomation.Action {
            onlyWhenClosed = false
            let action = automation.preferencesChanged(
                includeDisplay: true, skipIfExternal: true, onlyWhenLidClosed: false,
                remoteModeOn: remoteMode, hasExternal: external, powerAllowsDisplay: power,
                isActive: active, isRebuilding: rebuilding
            )
            apply(action)
            return action
        }

        mutating func manuallyStart() {
            active = true
            automation.cancelPendingStart()
        }

        private mutating func apply(_ action: RemoteDisplayAutomation.Action) {
            switch action {
            case .none: break
            case .start:
                active = true
                rebuilding = false
                automation.cancelPendingStart()
            case .stop:
                active = false
                rebuilding = false
            }
        }

        var modeStatus: RemoteModeStatus {
            RemoteModeStatus(
                otherParts: [],
                displaySatisfied: RemoteDisplayAutomation.isRequirementSatisfied(
                    hasExternal: external, skipIfExternal: true,
                    isActive: active, isRebuilding: rebuilding,
                    onlyWhenLidClosed: onlyWhenClosed, lidState: lid
                ),
                displayPaused: automation.isWaitingForLid || automation.isWaitingForPower
            )
        }
    }

    func testBatteryPauseAppliesRegardlessOfLidStateAndOption() {
        for (enabled, lid) in [(false, LidState.open), (true, .closed), (true, .open), (true, .unknown)] {
            for rebuilding in [false, true] {
                var session = Session(lid: lid, onlyWhenClosed: enabled)
                session.begin()
                session.manuallyStart()
                session.active = !rebuilding
                session.rebuilding = rebuilding
                session.power = false
                XCTAssertEqual(session.update(), .stop, "Option: \(enabled), lid: \(lid)")
                XCTAssertFalse(session.active)
                XCTAssertFalse(session.rebuilding)
                XCTAssertTrue(session.automation.isDisplayPausedForPower)

                session.power = true
                let canCreate = !enabled || lid == .closed
                XCTAssertEqual(session.update(), canCreate ? .start : .none)
                XCTAssertEqual(session.active, canCreate)
                if !canCreate {
                    XCTAssertTrue(session.automation.isWaitingForLid)
                    XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                    session.lid = .closed
                    XCTAssertEqual(session.update(lidOnlyChange: true), .start)
                }
            }
        }
    }

    func testExternalDisplayPauseAppliesRegardlessOfLidStateAndOption() {
        for (enabled, lid) in [(false, LidState.open), (true, .closed), (true, .open), (true, .unknown)] {
            for rebuilding in [false, true] {
                var session = Session(lid: lid, onlyWhenClosed: enabled)
                session.begin()
                session.manuallyStart()
                session.active = !rebuilding
                session.rebuilding = rebuilding
                session.external = true
                XCTAssertEqual(session.update(), .stop, "Option: \(enabled), lid: \(lid)")
                XCTAssertFalse(session.active)
                XCTAssertFalse(session.rebuilding)
                XCTAssertTrue(session.automation.isWaitingForExternalDisplay)

                session.external = false
                let canCreate = !enabled || lid == .closed
                XCTAssertEqual(session.update(), canCreate ? .start : .none)
                XCTAssertEqual(session.active, canCreate)
                if !canCreate {
                    XCTAssertTrue(session.automation.isWaitingForLid)
                    XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                    session.lid = .closed
                    XCTAssertEqual(session.update(lidOnlyChange: true), .start)
                }
            }
        }
    }

    func testManualDisplayRecoveryWaitsForAllConditionsInEveryEventOrder() {
        for lid in [LidState.open, .unknown] {
            for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
                var session = Session(lid: lid)
                session.begin()
                session.manuallyStart()
                session.power = false
                session.external = true
                XCTAssertEqual(session.update(), .stop)

                for (index, event) in order.enumerated() {
                    switch event {
                    case 0: session.lid = .closed
                    case 1: session.power = true
                    default: session.external = false
                    }
                    XCTAssertEqual(session.update(lidOnlyChange: event == 0), index == 2 ? .start : .none,
                                   "Lid: \(lid), recovery order: \(order)")
                    XCTAssertEqual(session.active, index == 2)
                    XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                }
            }
        }
    }

    func testEnteringModePreservesExistingScreenAndRebuildWithoutConfirmedClosedLid() {
        for lid in [LidState.open, .unknown] {
            for rebuilding in [false, true] {
                var session = Session(lid: lid, active: !rebuilding, rebuilding: rebuilding)
                XCTAssertEqual(session.begin(), .none)
                XCTAssertEqual(session.active, !rebuilding)
                XCTAssertEqual(session.rebuilding, rebuilding)
                XCTAssertFalse(session.automation.isWaitingForLid)
            }
        }
    }

    func testEnteringModeStillPausesExistingScreenOnBatteryForEveryLidState() {
        for lid in [LidState.open, .closed, .unknown, .unavailable] {
            for rebuilding in [false, true] {
                var session = Session(lid: lid, power: false, active: !rebuilding, rebuilding: rebuilding)
                XCTAssertEqual(session.begin(), .stop)
                XCTAssertFalse(session.active)
                XCTAssertFalse(session.rebuilding)
                XCTAssertTrue(session.automation.isDisplayPausedForPower)
            }
        }
    }

    func testUnknownReadAndRecoveryDoNotRemoveOrRecreateExistingScreen() {
        for rebuilding in [false, true] {
            var session = Session(lid: .closed)
            session.begin()
            session.active = !rebuilding
            session.rebuilding = rebuilding
            session.lid = .unknown
            XCTAssertEqual(session.update(lidOnlyChange: true), .none)
            XCTAssertEqual(session.active, !rebuilding)
            XCTAssertEqual(session.rebuilding, rebuilding)

            session.lid = .closed
            XCTAssertEqual(session.update(lidOnlyChange: true), .none)
            XCTAssertEqual(session.active, !rebuilding)
            XCTAssertEqual(session.rebuilding, rebuilding)
        }
    }

    func testConfirmedOpeningStillStopsAfterAnIntermediateReadFailure() {
        var session = Session(lid: .closed)
        session.begin()
        session.lid = .unknown
        XCTAssertEqual(session.update(lidOnlyChange: true), .none)
        session.lid = .open
        XCTAssertEqual(session.update(lidOnlyChange: true), .stop)
        XCTAssertFalse(session.active)
        XCTAssertTrue(session.automation.isWaitingForLid)
        session.lid = .closed
        XCTAssertEqual(session.update(lidOnlyChange: true), .start)
    }

    func testReadRecoveryDoesNotApplyBatteryPolicyToManuallyStartedDisplay() {
        for lid in [LidState.closed, .unavailable] {
            var session = Session(lid: lid, power: false)
            session.begin()
            session.manuallyStart()
            session.lid = .unknown
            XCTAssertEqual(session.update(lidOnlyChange: true), .none)
            session.lid = lid
            XCTAssertEqual(session.update(lidOnlyChange: true), .none)
            XCTAssertTrue(session.active)
            // A real power/external event still applies the ordinary battery policy.
            session.external = true
            XCTAssertEqual(session.update(), .stop)
        }
    }

    func testConfirmingClosedLidStillResumesInitialUnknownWait() {
        var session = Session(lid: .unknown)
        XCTAssertEqual(session.begin(), .none)
        XCTAssertTrue(session.automation.isWaitingForLid)
        session.lid = .closed
        XCTAssertEqual(session.update(lidOnlyChange: true), .start)
        XCTAssertTrue(session.active)
    }

    func testReadFailureWhileOpenDoesNotInventAnOpeningAndCloseManualScreen() {
        var session = Session()
        session.begin()
        session.manuallyStart()
        session.lid = .unknown
        XCTAssertEqual(session.update(lidOnlyChange: true), .none)
        session.lid = .open
        XCTAssertEqual(session.update(lidOnlyChange: true), .none)
        XCTAssertTrue(session.active)
    }

    func testDisablingLidOptionResumesPendingCreationWithoutEndingDisplayOnlyMode() {
        for power in [false, true] {
            for external in [false, true] {
                var session = Session(external: external, power: power)
                session.begin()
                XCTAssertEqual(session.automation.isWaitingForLid, power && !external)
                XCTAssertEqual(session.disableLidOption(), power && !external ? .start : .none)
                XCTAssertFalse(session.automation.isWaitingForLid)
                XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                XCTAssertNotEqual(session.modeStatus.state(remoteModeOn: true), .off)

                session.power = true
                session.update()
                session.external = false
                session.update()
                XCTAssertTrue(session.active)
                XCTAssertEqual(session.modeStatus.state(remoteModeOn: true), .on)
            }
        }
    }

    func testDisablingLidOptionDoesNotRestartManualShutdownOrInactiveMode() {
        var manuallyStopped = Session(lid: .closed)
        manuallyStopped.begin()
        manuallyStopped.active = false
        XCTAssertEqual(manuallyStopped.disableLidOption(), .none)
        XCTAssertFalse(manuallyStopped.active)

        var stoppedMode = Session()
        stoppedMode.begin()
        stoppedMode.remoteMode = false
        XCTAssertEqual(stoppedMode.disableLidOption(), .none)
        XCTAssertFalse(stoppedMode.active)
        XCTAssertFalse(stoppedMode.automation.isWaitingForLid)
    }

    func testNoLidHardwareIgnoresLidOptionButKeepsPowerAndExternalPolicy() {
        for power in [false, true] {
            for external in [false, true] {
                var session = Session(lid: .unavailable, external: external, power: power)
                XCTAssertEqual(session.begin(), power && !external ? .start : .none)
                XCTAssertFalse(session.automation.isWaitingForLid)
                XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                session.power = true
                session.update()
                session.external = false
                session.update()
                XCTAssertTrue(session.active)
            }
        }
    }

    func testDetectingNoLidHardwareReleasesInitialUnknownWait() {
        for power in [false, true] {
            for external in [false, true] {
                var session = Session(lid: .unknown, external: external, power: power)
                session.begin()
                XCTAssertEqual(session.automation.isWaitingForLid, power && !external)
                session.lid = .unavailable
                XCTAssertEqual(session.update(lidOnlyChange: true), power && !external ? .start : .none)
                XCTAssertFalse(session.automation.isWaitingForLid)
                XCTAssertFalse(session.modeStatus.shouldExit(hadOtherEnabled: false))
                session.power = true
                session.update()
                session.external = false
                session.update()
                XCTAssertTrue(session.active)
            }
        }
    }
}
