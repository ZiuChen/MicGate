import XCTest
@testable import MicGateCore

final class HIDControllerMappingTests: XCTestCase {
    private func report(mask: UInt32) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        bytes[0] = 0x30
        bytes[3] = UInt8(mask & 0xFF)
        bytes[4] = UInt8((mask >> 8) & 0xFF)
        bytes[5] = UInt8((mask >> 16) & 0xFF)
        return bytes
    }

    func testHomeMaskIsAtTheObservedReportPosition() {
        let mask = MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: report(mask: 0x001000))
        XCTAssertEqual(mask, 0x001000)
        XCTAssertEqual(mask! & MicGateHIDMapping.homeMask, MicGateHIDMapping.homeMask)
    }

    func testOtherReportAndShortReportAreRejected() {
        XCTAssertNil(MicGateHIDMapping.buttonMask(reportID: 0x21, bytes: report(mask: 0x001000)))
        XCTAssertNil(MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: [0x30, 0, 0]))
    }

    func testTrackerIgnoresInitialBaselineAndRepeatedReports() {
        var tracker = HomeButtonTracker()
        XCTAssertFalse(tracker.accept(mask: 0, at: 0))
        XCTAssertTrue(tracker.accept(mask: 0x001000, at: 1.0))
        XCTAssertFalse(tracker.accept(mask: 0x001000, at: 1.1))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.2))
        XCTAssertFalse(tracker.accept(mask: 0x001000, at: 1.24))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.3))
        XCTAssertTrue(tracker.accept(mask: 0x001000, at: 1.6))
    }

    func testTrackerIgnoresHomeWhenAnotherButtonIsHeld() {
        var tracker = HomeButtonTracker()
        XCTAssertFalse(tracker.accept(mask: 0, at: 0))
        XCTAssertFalse(tracker.accept(mask: 0x001000 | 0x000004, at: 1.0))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.1))
        XCTAssertTrue(tracker.accept(mask: 0x001000, at: 1.3))
    }

    func testResetMakesNextReportABaseline() {
        var tracker = HomeButtonTracker()
        XCTAssertFalse(tracker.accept(mask: 0, at: 0))
        XCTAssertTrue(tracker.accept(mask: 0x001000, at: 1.0))
        tracker.reset()
        XCTAssertFalse(tracker.accept(mask: 0x001000, at: 2.0))
        XCTAssertFalse(tracker.accept(mask: 0, at: 2.1))
        XCTAssertTrue(tracker.accept(mask: 0x001000, at: 2.5))
    }

    func testObservedButtonsFromTheSecondTestMapToDistinctMasks() {
        XCTAssertEqual(MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: report(mask: 0x000100)), 0x000100)
        XCTAssertEqual(MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: report(mask: 0x000200)), 0x000200)
        XCTAssertEqual(MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: report(mask: 0x000400)), 0x000400)
        XCTAssertEqual(MicGateHIDMapping.buttonMask(reportID: 0x30, bytes: report(mask: 0x000800)), 0x000800)
    }
}
