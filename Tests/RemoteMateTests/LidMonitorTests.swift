import XCTest
@testable import RemoteMate

final class LidMonitorTests: XCTestCase {
    func testReadsPhysicalLidIndependentlyOfSleepPolicy() {
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": true, "AppleClamshellCausesSleep": false]), .closed)
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": false, "AppleClamshellCausesSleep": true]), .open)
    }

    func testMissingLidOnReadableHardwareIsUnavailable() {
        XCTAssertEqual(LidState.read(from: [:]), .unavailable)
    }

    func testPreviouslyDetectedLidDoesNotBecomeUnavailableWhenPropertyDisappears() {
        XCTAssertEqual(LidState.read(from: [:], hasDetectedLid: true), .unknown)
        XCTAssertEqual(LidState.read(from: nil, hasDetectedLid: true), .unknown)
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": true], hasDetectedLid: true), .closed)
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": false], hasDetectedLid: true), .open)
    }

    func testReadFailuresAndInvalidStateRemainUnknown() {
        XCTAssertEqual(LidState.read(from: nil), .unknown)
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": "closed"]), .unknown)
        XCTAssertEqual(LidState.read(from: ["AppleClamshellState": 1]), .unknown)
    }
}
