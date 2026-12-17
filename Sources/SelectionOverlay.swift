import AppKit

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Shows the frozen screenshot dimmed; the dragged region is revealed at full brightness.
final class OverlayView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    let shot: ScreenShot
    private let nsImage: NSImage
    private var start: NSPoint?
    private var selection: NSRect?
    var onSelect: ((NSRect) -> Void)?
    var onCancel: (() -> Void)?

    init(shot: ScreenShot) {
        self.shot = shot
        self.nsImage = NSImage(cgImage: shot.image, size: shot.screen.frame.size)
        super.init(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()
        guard let sel = selection, sel.width > 0, sel.height > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: sel).addClip()
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.setStroke()
        let border = NSBezierPath(rect: sel.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        border.stroke()

        // size label in real pixels
        let scale = shot.screen.backingScaleFactor
        let text = "\(Int(sel.width * scale)) × \(Int(sel.height * scale))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = text.size(withAttributes: attrs)
        let pad: CGFloat = 6
        var box = NSRect(x: sel.minX, y: sel.minY - size.height - pad * 2 - 4,
                         width: size.width + pad * 2, height: size.height + pad)
        if box.minY < 0 { box.origin.y = sel.maxY + 4 }
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: box.minX + pad, y: box.minY + pad / 2), withAttributes: attrs)
    }

    private func normalized(_ a: NSPoint, _ b: NSPoint) -> NSRect {
        NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    private func invalidate(_ rect: NSRect?) {
        if let rect { setNeedsDisplay(rect.insetBy(dx: -80, dy: -80)) } else { needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        selection = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let old = selection
        let new = normalized(start, convert(event.locationInWindow, from: nil)).intersection(bounds)
        selection = new
        invalidate(old.map { $0.union(new) } ?? new)
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        guard let sel = selection, sel.width >= 4, sel.height >= 4 else {
            selection = nil
            needsDisplay = true
            return
        }
        onSelect?(sel)
    }

    override func rightMouseDown(with event: NSEvent) { onCancel?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }
}

/// Owns one overlay window per display and reports the chosen crop.
final class SelectionCoordinator {
    private var windows: [OverlayWindow] = []
    private var finished = true

    func begin(_ shots: [ScreenShot], completion: @escaping (CGImage?) -> Void) {
        finished = false
        let mouse = NSEvent.mouseLocation
        var keyWindow: OverlayWindow?
        var keyView: OverlayView?

        for shot in shots {
            let window = OverlayWindow(contentRect: shot.screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            window.setFrame(shot.screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = OverlayView(shot: shot)
            view.onSelect = { [weak self] rect in self?.finish(shot: shot, rect: rect, completion: completion) }
            view.onCancel = { [weak self] in self?.finish(shot: nil, rect: .zero, completion: completion) }
            window.contentView = view
            windows.append(window)

            if shot.screen.frame.contains(mouse) || keyWindow == nil {
                keyWindow = window
                keyView = view
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        windows.forEach { $0.orderFrontRegardless() }
        keyWindow?.makeKeyAndOrderFront(nil)
        if let keyView { keyWindow?.makeFirstResponder(keyView) }
        windows.forEach { $0.invalidateCursorRects(for: $0.contentView!) }
        NSCursor.crosshair.set()
    }

    private func finish(shot: ScreenShot?, rect: NSRect, completion: @escaping (CGImage?) -> Void) {
        guard !finished else { return }
        finished = true
        windows.forEach { $0.orderOut(nil); $0.contentView = nil }
        windows.removeAll()

        var result: CGImage?
        if let shot {
            let s = CGFloat(shot.image.width) / shot.screen.frame.width
            let px = CGRect(x: (rect.minX * s).rounded(), y: (rect.minY * s).rounded(),
                            width: (rect.width * s).rounded(), height: (rect.height * s).rounded())
                .intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
            result = shot.image.cropping(to: px)
        }
        DispatchQueue.main.async { completion(result) }
    }
}
