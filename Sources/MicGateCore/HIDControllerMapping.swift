import Foundation

/// Mappings confirmed against the three Beitong BTP-KP20 connection modes
/// MicGate supports.
///
/// NS / Switch mode (BTP-KP20 NS, 0x057E:0x2009):
/// The controller declares ordinary HID buttons at the start of report 0x30, but its
/// real Switch-style layout puts the timer in byte 1, battery state in byte 2 and
/// the button bits in bytes 3...5.  Apple's decoded IOHIDValue button values are
/// therefore wrong for this device; the raw report must be used.
///
/// 2.4 GHz receiver XInput mode (BTP-KP20 BFM, 0x20BC:0x5128):
/// Report 0x03 is 11 bytes: byte 2 is the hat switch, bytes 3...4 are the 15
/// button bits plus the Consumer 0x69 bit, followed by the axes.
///
/// Bluetooth XInput mode (enumerates as an Xbox Wireless Controller,
/// 0x045E:0x02E0): report 0x01 (16 bytes) carries the buttons in bytes
/// 14...15 (10 bits). The Guide / Home button is the System Main Menu usage
/// in its own report 0x02, whose only data byte is 1 while it is held.
/// Home is bit 12 in the NS and 2.4 GHz XInput masks, and represents the
/// report 0x02 bit for the Bluetooth Xbox mode.
public enum MicGateHIDMapping {
    public static let reportID: UInt32 = 0x30

    /// Home is bit 12 in the 24-bit button mask, i.e. report byte 4 bit 4.
    public static let homeMask: UInt32 = 0x001000

    /// Returns the 24-bit button mask from a raw report, or nil for a different
    /// report or a report that is too short to contain it.
    public static func buttonMask(reportID: UInt32, bytes: [UInt8]) -> UInt32? {
        guard reportID == Self.reportID,
              bytes.count >= 6,
              bytes[0] == UInt8(Self.reportID) else { return nil }
        return UInt32(bytes[3])
            | (UInt32(bytes[4]) << 8)
            | (UInt32(bytes[5]) << 16)
    }

    public static let xinputReportID: UInt32 = 0x03

    /// Returns the 16-bit button field from a 2.4G / XInput raw report.
    /// The low 15 bits are buttons 1...15 and bit 15 is the Consumer 0x69 bit.
    public static func xinputButtonMask(reportID: UInt32, bytes: [UInt8]) -> UInt32? {
        guard reportID == Self.xinputReportID,
              bytes.count >= 5,
              bytes[0] == UInt8(Self.xinputReportID) else { return nil }
        return UInt32(bytes[3]) | (UInt32(bytes[4]) << 8)
    }

    /// Returns the button mask for either confirmed controller mode.
    public static func supportedButtonMask(reportID: UInt32, bytes: [UInt8]) -> UInt32? {
        buttonMask(reportID: reportID, bytes: bytes)
            ?? xinputButtonMask(reportID: reportID, bytes: bytes)
    }

    public static let xboxBluetoothButtonReportID: UInt32 = 0x01
    public static let xboxBluetoothGuideReportID: UInt32 = 0x02

    /// The 10-bit button field of the Bluetooth Xbox report 0x01 (bytes 14...15).
    public static func xboxBluetoothButtonMask(reportID: UInt32, bytes: [UInt8]) -> UInt32? {
        guard reportID == Self.xboxBluetoothButtonReportID,
              bytes.count >= 16,
              bytes[0] == UInt8(Self.xboxBluetoothButtonReportID) else { return nil }
        return UInt32(bytes[14]) | (UInt32(bytes[15] & 0x03) << 8)
    }

    /// The Guide / Home bit from the Bluetooth Xbox report 0x02 (System Main Menu).
    public static func xboxBluetoothGuidePressed(reportID: UInt32, bytes: [UInt8]) -> Bool? {
        guard reportID == Self.xboxBluetoothGuideReportID,
              bytes.count >= 2,
              bytes[0] == UInt8(Self.xboxBluetoothGuideReportID) else { return nil }
        return (bytes[1] & 0x01) != 0
    }
}

/// Turns raw button masks into a single Home "click" event.
public struct HomeButtonTracker {
    public let homeMask: UInt32
    public let minimumInterval: TimeInterval
    private var previousMask: UInt32?
    private var lastAcceptedAt: TimeInterval = -.infinity

    public init(homeMask: UInt32 = MicGateHIDMapping.homeMask,
                minimumInterval: TimeInterval = 0.25) {
        self.homeMask = homeMask
        self.minimumInterval = minimumInterval
    }

    /// Call for every report that carries a button mask.
    /// Returns true once for a rising edge where Home is the only pressed button.
    /// A press with another button held, a repeated report and contact bounce do
    /// not trigger a second toggle.
    public mutating func accept(mask: UInt32, at time: TimeInterval) -> Bool {
        defer { previousMask = mask }

        // The first report establishes the baseline and can never toggle.
        guard let previous = previousMask else { return false }
        guard (mask & homeMask) != 0, (previous & homeMask) == 0 else { return false }
        guard mask == homeMask else { return false }
        guard time - lastAcceptedAt >= minimumInterval else { return false }

        lastAcceptedAt = time
        return true
    }

    /// Forget the current hold state, for example after a controller disconnect.
    public mutating func reset() {
        previousMask = nil
        lastAcceptedAt = -.infinity
    }
}
