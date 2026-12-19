import AppKit
import AVFoundation
import CoreAudio

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let log = AppLog.shared
    private let router = AudioRouter()
    private let hid = HIDControllerWatcher()

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var isVoiceOn = false
    private var audioReady = false
    private var lastAudioError: String?
    private var micAuthorized = false
    private var selectedInput: AudioDeviceInfo?
    private var blackHole: AudioDeviceInfo?
    private var observers: [NSObjectProtocol] = []
    private var didStartHID = false
    private lazy var hud = VoiceHUD()
    private lazy var statusIcons = StatusIconFactory.makePair()
    private var lastLoggedVoiceIconState: Bool?

    private enum DefaultsKey {
        static let inputUID = "inputDeviceUID"
    }

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        log.write("MicGate launched (pid \(ProcessInfo.processInfo.processIdentifier))")

        makeStatusItem()
        wireCallbacks()
        observeSystemEvents()
        resolveAndStartAudio(requestPermission: true)
        startHID()
        updateStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        log.write("MicGate terminating; forcing voice off")
        isVoiceOn = false
        router.stop()
        hid.stop()
    }

    // MARK: - Status item and menu

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.alignment = .center

        menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        updateStatusItem()
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }

        let description = isVoiceOn ? "MicGate 语音：开麦中" : "MicGate 语音：已静音"
        // Both images are built from the same base microphone glyph. The muted
        // state adds a slash to that same glyph, so the body cannot shift.
        // They stay template-rendered monochrome — only the glyph shape changes.
        let image = isVoiceOn ? statusIcons.normal : statusIcons.muted
        button.image = image
        button.contentTintColor = nil
        if !audioReady {
            button.toolTip = "MicGate：音频未就绪"
        } else if isVoiceOn {
            button.toolTip = "语音：开麦中（Home 切换）"
        } else {
            button.toolTip = "语音：已静音（Home 切换）"
        }
        button.setAccessibilityLabel(description)

        if lastLoggedVoiceIconState != isVoiceOn {
            lastLoggedVoiceIconState = isVoiceOn
            log.write("Status icon state=\(isVoiceOn), imageSize=\(image.size), buttonFrame=\(button.frame)")
        }

        hud.setVisible(audioReady && isVoiceOn)
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func addItem(_ title: String, action: Selector? = nil, enabled: Bool = true, to target: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        item.isEnabled = enabled
        target.addItem(item)
        return item
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let heading = isVoiceOn ? "语音：开麦中" : "语音：已静音"
        _ = addItem(heading, enabled: false, to: menu)
        _ = addItem(isVoiceOn ? "关闭语音（Home）" : "开启语音（Home）",
                    action: #selector(toggleFromMenu), to: menu)

        if let error = lastAudioError {
            _ = addItem("音频未就绪：\(error)", enabled: false, to: menu)
        } else if audioReady, let input = selectedInput {
            _ = addItem("音频：\(input.name) → BlackHole 2ch", enabled: false, to: menu)
            _ = addItem(router.routeSummary, enabled: false, to: menu)
        }

        menu.addItem(.separator())

        let micItem = NSMenuItem(title: "麦克风", action: nil, keyEquivalent: "")
        let micMenu = NSMenu()
        micMenu.autoenablesItems = false
        let candidates = AudioDevices.inputCandidates()
        if candidates.isEmpty {
            let empty = NSMenuItem(title: "没有可用的麦克风", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            micMenu.addItem(empty)
        } else {
            let defaultID = AudioDevices.defaultInputDeviceID()
            for device in candidates {
                var title = "\(device.name)  ·  \(Int(device.nominalSampleRate)) Hz"
                if defaultID == device.id { title += "（系统默认）" }
                let item = NSMenuItem(title: title, action: #selector(selectInputFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device.uid
                item.isEnabled = true
                item.state = (selectedInput?.uid == device.uid) ? .on : .off
                micMenu.addItem(item)
            }
        }
        micItem.submenu = micMenu
        menu.addItem(micItem)

        let outputText: String
        if let blackHole {
            outputText = "输出：\(blackHole.name)"
        } else {
            outputText = "输出：找不到 BlackHole 2ch"
        }
        _ = addItem(outputText, enabled: false, to: menu)

        let controllerText: String
        if hid.isConnected {
            controllerText = "Home 键：\(hid.productName) 已连接"
        } else if !hid.accessGranted {
            controllerText = "Home 键：未连接（可能缺少输入监控权限）"
        } else {
            controllerText = "Home 键：未检测到手柄"
        }
        _ = addItem(controllerText, enabled: false, to: menu)

        menu.addItem(.separator())
        _ = addItem("重新连接设备与音频", action: #selector(reinitializeDevices), to: menu)

        let settingsItem = NSMenuItem(title: "打开系统设置", action: nil, keyEquivalent: "")
        let settingsMenu = NSMenu()
        settingsMenu.autoenablesItems = false
        let micSettings = NSMenuItem(title: "麦克风权限…", action: #selector(openMicrophoneSettings), keyEquivalent: "")
        micSettings.target = self
        micSettings.isEnabled = true
        settingsMenu.addItem(micSettings)
        let inputSettings = NSMenuItem(title: "输入监控权限…", action: #selector(openInputMonitoringSettings), keyEquivalent: "")
        inputSettings.target = self
        inputSettings.isEnabled = true
        settingsMenu.addItem(inputSettings)
        settingsItem.submenu = settingsMenu
        menu.addItem(settingsItem)

        _ = addItem("在 Finder 中显示日志", action: #selector(revealLogFile), to: menu)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 MicGate", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        quit.isEnabled = true
        menu.addItem(quit)
    }

    // MARK: - Audio setup and permission

    private func wireCallbacks() {
        hid.onHomePressed = { [weak self] in
            self?.toggleVoice(reason: "Home")
        }

        hid.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            if !connected { self.forceVoiceOff(reason: "controller disconnected") }
            self.updateStatusItem()
        }
    }

    private func startHID() {
        guard !didStartHID else { return }
        didStartHID = true
        hid.start()
        updateStatusItem()
    }

    private func chooseInputDevice() -> AudioDeviceInfo? {
        let candidates = AudioDevices.inputCandidates()
        if let saved = UserDefaults.standard.string(forKey: DefaultsKey.inputUID),
           let device = candidates.first(where: { $0.uid == saved }) {
            return device
        }
        if let defaultID = AudioDevices.defaultInputDeviceID(),
           let device = candidates.first(where: { $0.id == defaultID }) {
            return device
        }
        return candidates.first
    }

    private func resolveAndStartAudio(requestPermission: Bool) {
        blackHole = AudioDevices.blackHole2ch()
        selectedInput = chooseInputDevice()

        guard blackHole != nil else {
            failAudio("找不到 BlackHole 2ch，请确认虚拟声卡已经安装")
            return
        }
        guard selectedInput != nil else {
            failAudio("没有可用的麦克风输入设备")
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micAuthorized = true
            startRouter()
        case .notDetermined:
            micAuthorized = false
            lastAudioError = "等待麦克风权限授权"
            updateStatusItem()
            if requestPermission {
                log.write("Requesting microphone permission")
                NSApp.activate(ignoringOtherApps: true)
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    DispatchQueue.main.async {
                        self?.log.write("Microphone permission response: \(granted)")
                        self?.resolveAndStartAudio(requestPermission: false)
                    }
                }
            }
        case .denied, .restricted:
            micAuthorized = false
            failAudio("麦克风权限未授权")
        @unknown default:
            micAuthorized = false
            failAudio("未知的麦克风权限状态")
        }
    }

    private func startRouter() {
        guard micAuthorized, let input = selectedInput, let blackHole else { return }
        do {
            try router.start(input: input, blackHole: blackHole)
            audioReady = true
            lastAudioError = nil
            router.setGate(open: isVoiceOn)
            log.write("Audio ready: \(router.routeSummary)")
        } catch {
            audioReady = false
            router.stop()
            failAudio(error.localizedDescription)
            return
        }
        updateStatusItem()
    }

    private func failAudio(_ message: String) {
        audioReady = false
        lastAudioError = message
        log.write("AUDIO ERROR: \(message)")
        updateStatusItem()
    }

    private func toggleVoice(reason: String) {
        if !audioReady {
            log.write("Toggle ignored (reason=\(reason)): \(lastAudioError ?? "audio not ready")")
            updateStatusItem()
            return
        }
        if isVoiceOn {
            router.setGate(open: false)
            isVoiceOn = false
            log.write("Voice OFF (reason=\(reason))")
        } else {
            if router.setGate(open: true) {
                isVoiceOn = true
                lastAudioError = nil
                log.write("Voice ON (reason=\(reason))")
            } else {
                lastAudioError = "无法启动麦克风"
                log.write("Voice ON failed (reason=\(reason))")
            }
        }
        updateStatusItem()
    }

    private func forceVoiceOff(reason: String) {
        let wasOn = isVoiceOn
        isVoiceOn = false
        router.setGate(open: false)
        if wasOn { log.write("Voice forced OFF (reason=\(reason))") }
        updateStatusItem()
    }

    private func reloadAudio(reason: String) {
        log.write("Reinitializing audio (reason=\(reason))")
        forceVoiceOff(reason: reason)
        audioReady = false
        router.stop()
        resolveAndStartAudio(requestPermission: false)
    }

    // MARK: - System events

    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.forceVoiceOff(reason: "system sleep")
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.forceVoiceOff(reason: "screens slept")
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reloadAudio(reason: "system wake")
        })

        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.forceVoiceOff(reason: "screen locked")
        })
    }

    // MARK: - Menu actions

    @objc private func toggleFromMenu() {
        toggleVoice(reason: "menu")
    }

    @objc private func selectInputFromMenu(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        UserDefaults.standard.set(uid, forKey: DefaultsKey.inputUID)
        log.write("Selected microphone uid=\(uid)")
        reloadAudio(reason: "microphone selection")
    }

    @objc private func reinitializeDevices() {
        hid.stop()
        didStartHID = false
        startHID()
        reloadAudio(reason: "menu reconnect")
    }

    @objc private func openMicrophoneSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func revealLogFile() {
        NSWorkspace.shared.activateFileViewerSelecting([log.fileURL])
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
