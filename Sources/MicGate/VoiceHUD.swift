import AppKit
import QuartzCore

/// A tiny non-activating frosted-glass HUD shown near the top-center of the
/// screen while the microphone gate is open.
///
/// It is an accessory NSPanel that never becomes key or main, ignores mouse
/// events, joins all Spaces, and uses the full-screen auxiliary behavior.  It is
/// ordered in with orderFrontRegardless() so showing it never activates MicGate
/// or changes the game's full-screen space or keyboard focus.
final class VoiceHUD {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let log = AppLog.shared
    private let panel: Panel
    private static let glassSize = NSSize(width: 244, height: 86)
    private static let shadowMargin: CGFloat = 24
    private static let cornerRadius: CGFloat = 25
    private var windowSize: NSSize {
        NSSize(width: Self.glassSize.width + Self.shadowMargin * 2,
               height: Self.glassSize.height + Self.shadowMargin * 2)
    }
    private var isShown = false
    private var observer: NSObjectProtocol?

    init() {
        let windowSize = NSSize(width: Self.glassSize.width + Self.shadowMargin * 2,
                                height: Self.glassSize.height + Self.shadowMargin * 2)
        let glassRect = NSRect(x: Self.shadowMargin,
                               y: Self.shadowMargin,
                               width: Self.glassSize.width,
                               height: Self.glassSize.height)
        panel = Panel(contentRect: NSRect(origin: .zero, size: windowSize),
                      styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered,
                      defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Let Core Animation draw the shadow so it follows exactly the rounded
        // glass silhouette.  An NSWindow-generated shadow can leave a boxy halo
        // on a white desktop and ignores the rounded clip visually.
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.alphaValue = 0

        let root = NSView(frame: NSRect(origin: .zero, size: windowSize))
        root.wantsLayer = true
        root.layer?.masksToBounds = false
        root.layer?.shadowColor = NSColor.black.cgColor
        root.layer?.shadowOpacity = 0.30
        root.layer?.shadowRadius = 16
        root.layer?.shadowOffset = CGSize(width: 0, height: -5)
        root.layer?.shadowPath = CGPath(roundedRect: glassRect,
                                        cornerWidth: Self.cornerRadius,
                                        cornerHeight: Self.cornerRadius,
                                        transform: nil)

        let effect = NSVisualEffectView(frame: glassRect)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = Self.cornerRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        // An explicit rounded alpha mask keeps the behind-window material from
        // leaking a rectangular fringe outside the rounded corners.
        effect.maskImage = Self.roundedMask(size: Self.glassSize, radius: Self.cornerRadius)

        let symbol = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "麦克风已开启")
        let configured = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 30, weight: .semibold))
        let icon = NSImageView(image: configured ?? NSImage())
        icon.contentTintColor = .white
        icon.imageScaling = .scaleProportionallyDown
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = NSTextField(labelWithString: "麦克风已开启")
        label.font = NSFont.systemFont(ofSize: 18, weight: .semibold)
        label.textColor = NSColor.white.withAlphaComponent(0.96)
        label.lineBreakMode = .byClipping
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 13
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
        ])

        root.addSubview(effect)
        panel.contentView = root

        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            self?.repositionIfShown()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private static func roundedMask(size: NSSize, radius: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
    }

    /// Idempotent: repeated calls with the same state do not restart the fade.
    func setVisible(_ visible: Bool) {
        guard visible != isShown else { return }
        isShown = visible
        if visible {
            positionOnCurrentScreen()
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
            log.write("HUD shown on screen at \(panel.frame.origin)")
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 0
                self.log.write("HUD hidden")
            })
        }
    }

    func repositionIfShown() {
        guard isShown else { return }
        positionOnCurrentScreen()
    }

    private func positionOnCurrentScreen() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let size = windowSize
        let originX = (frame.midX - size.width / 2).rounded()
        // Center of the HUD is about 22% of the screen height above mid-screen.
        let originY = (frame.midY + frame.height * 0.22 - size.height / 2).rounded()
        panel.setFrameOrigin(NSPoint(x: originX, y: originY))
    }
}
