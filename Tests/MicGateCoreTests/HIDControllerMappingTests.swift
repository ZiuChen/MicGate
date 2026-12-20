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

    private func xinputReport(mask: UInt32, hat: UInt8 = 0x0F) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 11)
        bytes[0] = 0x03
        bytes[2] = hat
        bytes[3] = UInt8(mask & 0xFF)
        bytes[4] = UInt8((mask >> 8) & 0xFF)
        bytes[5] = 0x80
        bytes[6] = 0x80
        bytes[7] = 0x76
        bytes[8] = 0x87
        return bytes
    }

    func testXInputHomeMaskIsAtTheObservedReportPosition() {
        // Observed on the 2.4G receiver (20BC:5128) while Home was pressed.
        let pressed = xinputReport(mask: 0x1000)
        XCTAssertEqual(pressed, [0x03, 0x00, 0x0F, 0x00, 0x10, 0x80, 0x80, 0x76, 0x87, 0x00, 0x00])
        XCTAssertEqual(MicGateHIDMapping.xinputButtonMask(reportID: 0x03, bytes: pressed), 0x1000)
        XCTAssertEqual(MicGateHIDMapping.supportedButtonMask(reportID: 0x03, bytes: pressed), 0x1000)
        XCTAssertEqual(MicGateHIDMapping.supportedButtonMask(reportID: 0x03, bytes: xinputReport(mask: 0)), 0)
    }

    func testXInputTrackerRequiresAHomeOnlyRisingEdge() {
        var tracker = HomeButtonTracker()
        XCTAssertFalse(tracker.accept(mask: 0, at: 0))
        XCTAssertTrue(tracker.accept(mask: 0x1000, at: 1.0))
        XCTAssertFalse(tracker.accept(mask: 0x1000, at: 1.1))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.2))
        XCTAssertFalse(tracker.accept(mask: 0x1000 | 0x0001, at: 1.3))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.4))
        XCTAssertTrue(tracker.accept(mask: 0x1000, at: 1.5))
    }

    func testXInputRejectsOtherReportIDsAndShortReports() {
        XCTAssertNil(MicGateHIDMapping.xinputButtonMask(reportID: 0x30, bytes: xinputReport(mask: 0x1000)))
        XCTAssertNil(MicGateHIDMapping.xinputButtonMask(reportID: 0x03, bytes: [0x03, 0x00, 0x0F, 0x00]))
        XCTAssertNil(MicGateHIDMapping.supportedButtonMask(reportID: 0x03, bytes: [0x03, 0x00, 0x0F, 0x00]))
    }

    private func xboxBluetoothButtonReport(buttons: UInt16) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes[0] = 0x01
        bytes[14] = UInt8(buttons & 0xFF)
        bytes[15] = UInt8((buttons >> 8) & 0x03)
        return bytes
    }

    func testXboxBluetoothReportsExposeTheHomeGuideBit() {
        // Observed on the Bluetooth XInput device (045E:02E0, Xbox Wireless Controller).
        XCTAssertEqual(MicGateHIDMapping.xboxBluetoothButtonMask(
            reportID: 0x01, bytes: [0x01, 0xFF, 0x7F, 0xFF, 0x7F, 0x5F, 0x76, 0x1F, 0x86,
                                     0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00]), 0)
        XCTAssertEqual(MicGateHIDMapping.xboxBluetoothButtonMask(
            reportID: 0x01, bytes: xboxBluetoothButtonReport(buttons: 0x0010)), 0x0010)
        XCTAssertEqual(MicGateHIDMapping.xboxBluetoothGuidePressed(reportID: 0x02, bytes: [0x02, 0x01]), true)
        XCTAssertEqual(MicGateHIDMapping.xboxBluetoothGuidePressed(reportID: 0x02, bytes: [0x02, 0x00]), false)
        XCTAssertNil(MicGateHIDMapping.xboxBluetoothGuidePressed(reportID: 0x01, bytes: [0x01, 0x01]))
        XCTAssertNil(MicGateHIDMapping.xboxBluetoothButtonMask(reportID: 0x02, bytes: [0x02, 0x01]))
    }

    func testXboxBluetoothTrackerRequiresHomeOnlyRisingEdge() {
        var tracker = HomeButtonTracker()
        XCTAssertFalse(tracker.accept(mask: 0, at: 0))
        XCTAssertTrue(tracker.accept(mask: 0x1000, at: 1.0))       // Guide report 0x02
        XCTAssertFalse(tracker.accept(mask: 0x1000, at: 1.1))
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.2))
        XCTAssertFalse(tracker.accept(mask: 0x1000 | 0x0001, at: 1.3)) // another button held
        XCTAssertFalse(tracker.accept(mask: 0, at: 1.4))
        XCTAssertTrue(tracker.accept(mask: 0x1000, at: 1.5))
    }
}
