import Foundation

/// Mapping confirmed against a Beitong BTP-KP20 NS controller in 2.4 GHz / Switch mode.
///
/// The controller declares ordinary HID buttons at the start of report 0x30, but its
/// real Switch-style layout puts the timer in byte 1, battery state in byte 2 and
/// the button bits in bytes 3...5.  Apple's decoded IOHIDValue button values are
/// therefore wrong for this device; the raw report must be used.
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
