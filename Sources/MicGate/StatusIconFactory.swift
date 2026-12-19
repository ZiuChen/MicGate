import AppKit

/// Builds both menu-bar glyphs from the exact same base microphone image so that
/// the microphone body does not move when toggling voice.  Apple's separate
/// `mic.slash.fill` symbol is wider and can look optically shifted beside
/// `mic.fill`; drawing the slash on top of the same glyph removes that ambiguity.
enum StatusIconFactory {
    static func makePair() -> (normal: NSImage, muted: NSImage) {
        let base = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil) ?? NSImage(size: NSSize(width: 14, height: 16))
        let canvas = NSSize(width: 18, height: 18)
        let baseSize = base.size
        let baseRect = NSRect(x: (canvas.width - baseSize.width) / 2,
                              y: (canvas.height - baseSize.height) / 2,
                              width: baseSize.width,
                              height: baseSize.height)

        func makeImage(muted: Bool) -> NSImage {
            let image = NSImage(size: canvas, flipped: false) { _ in
                base.draw(in: baseRect)
                guard muted else { return true }

                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: 3.2, y: 2.1))
                slash.line(to: NSPoint(x: 14.9, y: 15.7))
                slash.lineWidth = 1.65
                slash.lineCapStyle = .round

                // Erase a little around the line so the slash reads cleanly over
                // the microphone, then draw the slash itself.
                let cut = slash.copy() as! NSBezierPath
                cut.lineWidth = 3.3
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                cut.stroke()
                NSGraphicsContext.restoreGraphicsState()

                NSColor.black.setStroke()
                slash.stroke()
                return true
            }
            image.isTemplate = true
            return image
        }

        return (normal: makeImage(muted: false), muted: makeImage(muted: true))
    }
}
