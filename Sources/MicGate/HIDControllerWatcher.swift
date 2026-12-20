import Foundation
import IOKit
import IOKit.hid
import MicGateCore

private func hidInputReportCallback(context: UnsafeMutableRawPointer?,
                                    result: IOReturn,
                                    sender: UnsafeMutableRawPointer?,
                                    reportType: IOHIDReportType,
                                    reportID: UInt32,
                                    report: UnsafeMutablePointer<UInt8>,
                                    reportLength: CFIndex) {
    guard let context else { return }
    let watcher = Unmanaged<HIDControllerWatcher>.fromOpaque(context).takeUnretainedValue()
    watcher.consumeInputReport(reportID: reportID,
                               reportType: reportType,
                               report: report,
                               reportLength: reportLength)
}

private func hidDeviceMatchedCallback(context: UnsafeMutableRawPointer?,
                                      result: IOReturn,
                                      sender: UnsafeMutableRawPointer?,
                                      device: IOHIDDevice) {
    guard let context else { return }
    let watcher = Unmanaged<HIDControllerWatcher>.fromOpaque(context).takeUnretainedValue()
    watcher.markConnected(device: device)
}

private func hidDeviceRemovedCallback(context: UnsafeMutableRawPointer?,
                                      result: IOReturn,
                                      sender: UnsafeMutableRawPointer?,
                                      device: IOHIDDevice) {
    guard let context else { return }
    let watcher = Unmanaged<HIDControllerWatcher>.fromOpaque(context).takeUnretainedValue()
    watcher.markDisconnected()
}

/// Reads raw HID reports from the BTP-KP20 NS controller and emits a click when
/// its Home button is pressed while no other controller button is held.
final class HIDControllerWatcher {
    private let log = AppLog.shared
    private var manager: IOHIDManager?
    private var tracker = HomeButtonTracker()
    private var isStarted = false

    private(set) var isConnected = false
    private(set) var productName = ""
    private(set) var accessGranted = false

    var onHomePressed: (() -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?

    deinit { stop() }

    func start() {
        guard !isStarted else { return }

        let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        if access != kIOHIDAccessTypeGranted {
            let requested = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            log.write("HID access before open: raw=\(access.rawValue), requestAccess=\(requested)")
        }

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        let matching: [[String: Any]] = [
            // BTP-KP20 NS (Switch/Switch Pro mode)
            [kIOHIDVendorIDKey as String: 0x057E, kIOHIDProductIDKey as String: 0x2009],
            // BTP-KP20 BFM (2.4G receiver / XInput mode)
            [kIOHIDVendorIDKey as String: 0x20BC, kIOHIDProductIDKey as String: 0x5128],
            // BTP-KP20 in Bluetooth XInput mode (enumerates as an Xbox Wireless Controller)
            [kIOHIDVendorIDKey as String: 0x045E, kIOHIDProductIDKey as String: 0x02E0]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, hidDeviceMatchedCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, hidDeviceRemovedCallback, context)
        IOHIDManagerRegisterInputReportCallback(manager, hidInputReportCallback, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        let openResult = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        accessGranted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        log.write("HID manager open=\(openResult), accessGranted=\(accessGranted), devices=\(IOHIDManagerCopyDevices(manager) != nil)")
        isStarted = true

        if let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, let device = devices.first {
            markConnected(device: device)
        }
    }

    func stop() {
        if let manager {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            self.manager = nil
        }
        isStarted = false
    }

    func resetTracker() {
        resetInputState()
    }

    private func resetInputState() {
        tracker.reset()
        bluetoothButtons = 0
        bluetoothGuide = false
    }

    fileprivate func consumeInputReport(reportID: UInt32,
                                        reportType: IOHIDReportType,
                                        report: UnsafeMutablePointer<UInt8>,
                                        reportLength: CFIndex) {
        guard reportType == kIOHIDReportTypeInput, reportLength > 0 else { return }
        let bytes = Array(UnsafeBufferPointer(start: report, count: Int(reportLength)))
        if let mask = MicGateHIDMapping.supportedButtonMask(reportID: reportID, bytes: bytes) {
            // The manager is scheduled on the main run loop, so this callback is main-thread.
            if tracker.accept(mask: mask, at: ProcessInfo.processInfo.systemUptime) {
                log.write(String(format: "HID Home click accepted (mask=0x%06X)", mask))
                onHomePressed?()
            }
            return
        }

        // Bluetooth XInput (Xbox Wireless Controller): report 1 has the buttons
        // and report 2 is the Guide / Home bit, so combine the two states.
        if let buttons = MicGateHIDMapping.xboxBluetoothButtonMask(reportID: reportID, bytes: bytes) {
            bluetoothButtons = buttons
        } else if let guide = MicGateHIDMapping.xboxBluetoothGuidePressed(reportID: reportID, bytes: bytes) {
            bluetoothGuide = guide
        } else {
            return
        }

        let mask = bluetoothButtons | (bluetoothGuide ? MicGateHIDMapping.homeMask : 0)
        if tracker.accept(mask: mask, at: ProcessInfo.processInfo.systemUptime) {
            log.write(String(format: "HID Home click accepted (mask=0x%06X)", mask))
            onHomePressed?()
        }
    }

    private var bluetoothButtons: UInt32 = 0
    private var bluetoothGuide = false

    fileprivate func markConnected(device: IOHIDDevice) {
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "BTP-KP20"
        productName = name
        if !isConnected {
            isConnected = true
            resetInputState()
            log.write("HID controller connected: \(name)")
            onConnectionChanged?(true)
        }
    }

    fileprivate func markDisconnected() {
        guard isConnected else { return }
        isConnected = false
        productName = ""
        resetInputState()
        log.write("HID controller disconnected")
        onConnectionChanged?(false)
    }
}
