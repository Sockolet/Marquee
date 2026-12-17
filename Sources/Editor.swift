import AppKit

enum ToolKind: Int { case rectangle = 0, highlight, arrow, pen, crop }

struct Annotation {
    var kind: ToolKind
    var color: NSColor
    var lineWidth: CGFloat      // image pixels
    var points: [CGPoint]       // image pixels, origin top-left
}

struct EditorState {
    var image: CGImage
    var annotations: [Annotation] = []
}

/// All drawing happens in image-pixel space with a TOP-LEFT origin,
/// for both the on-screen canvas (flipped view) and the exported bitmap.
enum Renderer {
    static func normalized(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    static func draw(_ state: EditorState, in ctx: CGContext) {
        let size = CGSize(width: state.image.width, height: state.image.height)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(state.image, in: CGRect(origin: .zero, size: size))
        ctx.restoreGState()
        for a in state.annotations { draw(a, in: ctx) }
    }

    static func draw(_ a: Annotation, in ctx: CGContext) {
        guard let p0 = a.points.first, let p1 = a.points.last else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch a.kind {
        case .rectangle:
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.stroke(normalized(p0, p1))
        case .highlight:
            ctx.setFillColor(a.color.withAlphaComponent(0.35).cgColor)
            ctx.fill(normalized(p0, p1))
        case .arrow:
            let len = hypot(p1.x - p0.x, p1.y - p0.y)
            guard len > 1 else { return }
            let angle = atan2(p1.y - p0.y, p1.x - p0.x)
            let head = max(a.lineWidth * 4, 18)
            let base = CGPoint(x: p1.x - cos(angle) * head * 0.7, y: p1.y - sin(angle) * head * 0.7)
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.move(to: p0)
            ctx.addLine(to: len > head * 0.7 ? base : p0)
            ctx.strokePath()
            let left = CGPoint(x: p1.x - cos(angle - 0.45) * head, y: p1.y - sin(angle - 0.45) * head)
            let right = CGPoint(x: p1.x - cos(angle + 0.45) * head, y: p1.y - sin(angle + 0.45) * head)
            ctx.setFillColor(a.color.cgColor)
            ctx.move(to: p1); ctx.addLine(to: left); ctx.addLine(to: right); ctx.closePath()
            ctx.fillPath()
        case .pen:
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.addLines(between: a.points)
            ctx.strokePath()
        case .crop:
            break
        }
    }

    private static func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let spaces = [image.colorSpace, CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        for cs in spaces {
            if let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: 0, space: cs, bitmapInfo: info) { return ctx }
        }
        return nil
    }

    /// Burns the annotations into the pixels.
    static func flatten(_ state: EditorState) -> CGImage? {
        if state.annotations.isEmpty { return state.image }
        let w = state.image.width, h = state.image.height
        guard let ctx = makeContext(width: w, height: h, like: state.image) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        draw(state, in: ctx)
        return ctx.makeImage()
    }

    static func rotated(_ img: CGImage, clockwise: Bool) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = makeContext(width: h, height: w, like: img) else { return nil }
        if clockwise {
            ctx.translateBy(x: 0, y: CGFloat(w))
            ctx.rotate(by: -.pi / 2)
        } else {
            ctx.translateBy(x: CGFloat(h), y: 0)
            ctx.rotate(by: .pi / 2)
        }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

final class CanvasView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private(set) var state: EditorState
    private var undoStack: [EditorState] = []
    var tool: ToolKind = .rectangle
    var color: NSColor = .systemRed
    var lineWidth: CGFloat = 8
    var onCommit: (() -> Void)?

    private var drawing: Annotation?
    private var cropRect: CGRect?
    private var dragStart: CGPoint?

    init(image: CGImage) {
        state = EditorState(image: image)
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Replace the picture with a fresh capture (drops annotations and undo history).
    func reset(image: CGImage) {
        state = EditorState(image: image)
        undoStack.removeAll()
        drawing = nil
        cropRect = nil
        dragStart = nil
        needsDisplay = true
    }

    var finalImage: CGImage? { Renderer.flatten(state) }
    var pixelSize: CGSize { CGSize(width: state.image.width, height: state.image.height) }
    var canUndo: Bool { !undoStack.isEmpty }

    // MARK: geometry

    private var scale: CGFloat {
        let s = pixelSize
        let fit = min(bounds.width / s.width, bounds.height / s.height)
        let native = 1 / (window?.backingScaleFactor ?? 2)
        return max(0.01, min(fit, native))
    }

    private var imageRect: CGRect {
        let s = scale, p = pixelSize
        let w = p.width * s, h = p.height * s
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        let v = convert(event.locationInWindow, from: nil)
        let r = imageRect, s = scale, p = pixelSize
        return CGPoint(x: min(max((v.x - r.minX) / s, 0), p.width),
                       y: min(max((v.y - r.minY) / s, 0), p.height))
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.13, alpha: 1).setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect, s = scale, p = pixelSize
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: s, y: s)
        ctx.clip(to: CGRect(origin: .zero, size: p))
        ctx.interpolationQuality = .high
        Renderer.draw(state, in: ctx)
        if let d = drawing { Renderer.draw(d, in: ctx) }
        if let c = cropRect {
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.addRect(CGRect(origin: .zero, size: p))
            ctx.addRect(c)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(2 / s)
            ctx.setLineDash(phase: 0, lengths: [6 / s, 4 / s])
            ctx.stroke(c)
        }
        ctx.restoreGState()
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        dragStart = p
        switch tool {
        case .crop:
            cropRect = CGRect(origin: p, size: .zero)
        case .pen:
            drawing = Annotation(kind: .pen, color: color, lineWidth: lineWidth, points: [p, p])
        default:
            drawing = Annotation(kind: tool, color: color, lineWidth: lineWidth, points: [p, p])
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = imagePoint(event)
        if tool == .crop {
            cropRect = Renderer.normalized(start, p)
        } else if tool == .pen {
            drawing?.points.append(p)
        } else {
            drawing?.points = [start, p]
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; drawing = nil; cropRect = nil; needsDisplay = true }
        guard let start = dragStart else { return }
        let end = imagePoint(event)
        if tool == .crop {
            let r = Renderer.normalized(start, end).integral
            if r.width >= 8 && r.height >= 8 { applyCrop(r) }
            return
        }
        guard let a = drawing else { return }
        if tool != .pen && hypot(end.x - start.x, end.y - start.y) < 4 { return }
        pushUndo()
        state.annotations.append(a)
        onCommit?()
    }

    // MARK: edits

    private func pushUndo() {
        undoStack.append(state)
        if undoStack.count > 50 { undoStack.removeFirst() }
    }

    private func applyCrop(_ rect: CGRect) {
        guard let flat = Renderer.flatten(state),
              let cropped = flat.cropping(to: rect.intersection(CGRect(origin: .zero, size: pixelSize))) else { return }
        pushUndo()
        state = EditorState(image: cropped)
        onCommit?()
    }

    func rotate(clockwise: Bool) {
        guard let flat = Renderer.flatten(state),
              let rotated = Renderer.rotated(flat, clockwise: clockwise) else { return }
        pushUndo()
        state = EditorState(image: rotated)
        needsDisplay = true
        onCommit?()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        state = prev
        needsDisplay = true
        onCommit?()
    }
}

final class EditorWindow: NSWindow {
    var onUndo: (() -> Void)?
    var onCopy: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let c = event.charactersIgnoringModifiers {
            switch c {
            case "z": onUndo?(); return true
            case "c", "s": onCopy?(); return true
            case "w": close(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.keyCode == 36 { close() } else { super.keyDown(with: event) }
    }
}

final class EditorController: NSObject, NSWindowDelegate {
    let window: EditorWindow
    private let canvas: CanvasView
    private var fileURL: URL?
    private let status = NSTextField(labelWithString: "Saved & copied ✓")
    private var tools: NSSegmentedControl!
    private var syncTimer: Timer?
    private var dirty = false
    var onClose: ((EditorController) -> Void)?

    init(image: CGImage, fileURL: URL?) {
        self.fileURL = fileURL
        self.canvas = CanvasView(image: image)

        window = EditorWindow(contentRect: NSRect(origin: .zero, size: EditorController.contentSize(for: image)),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init()

        window.title = fileURL?.lastPathComponent ?? "Screenshot"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(width: 720, height: 260)
        window.onUndo = { [weak self] in self?.canvas.undo() }
        window.onCopy = { [weak self] in self?.sync(force: true) }
        buildUI()
        window.center()
        canvas.onCommit = { [weak self] in self?.contentChanged() }
    }

    /// Window content size that shows the image at native size, capped to 85% of the screen.
    private static func contentSize(for image: CGImage) -> NSSize {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main!
        let backing = screen.backingScaleFactor
        let maxW = screen.visibleFrame.width * 0.85, maxH = screen.visibleFrame.height * 0.85 - 44
        var w = CGFloat(image.width) / backing, h = CGFloat(image.height) / backing
        let fit = min(1, maxW / w, maxH / h)
        w *= fit; h *= fit
        return NSSize(width: max(w, 720), height: max(h, 260) + 44)
    }

    /// Reuse this window for a newer screenshot: the previous one is already on disk, so just swap.
    func load(image: CGImage, fileURL: URL?) {
        sync(force: false)                       // flush any unsynced edit into the OLD file first
        syncTimer?.invalidate()
        self.fileURL = fileURL
        canvas.reset(image: image)
        dirty = false
        status.stringValue = "Saved & copied ✓"
        window.title = fileURL?.lastPathComponent ?? "Screenshot"

        let old = window.frame
        window.setContentSize(EditorController.contentSize(for: image))
        window.setFrameTopLeftPoint(NSPoint(x: old.minX, y: old.maxY))   // grow/shrink from the same corner
        if let vis = window.screen?.visibleFrame, !vis.contains(window.frame) { window.center() }
        if window.isMiniaturized { window.deminiaturize(nil) }
    }

    // MARK: UI

    private func symbol(_ name: String, _ fallback: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: fallback)
    }

    private func button(_ symbolName: String, _ tip: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: tip, target: self, action: action)
        if let img = symbol(symbolName, tip) { b.image = img; b.title = ""; b.imagePosition = .imageOnly }
        b.bezelStyle = .texturedRounded
        b.toolTip = tip
        return b
    }

    private func buildUI() {
        let toolSpecs: [(String, String)] = [
            ("rectangle", "Rectangle"), ("highlighter", "Highlight"), ("arrow.up.right", "Arrow"),
            ("pencil.tip", "Pen"), ("crop", "Crop"),
        ]
        tools = NSSegmentedControl()
        tools.segmentCount = toolSpecs.count
        tools.trackingMode = .selectOne
        for (i, spec) in toolSpecs.enumerated() {
            if let img = symbol(spec.0, spec.1) { tools.setImage(img, forSegment: i) } else { tools.setLabel(spec.1, forSegment: i) }
            tools.setToolTip(spec.1, forSegment: i)
            tools.setWidth(36, forSegment: i)
        }
        tools.selectedSegment = 0
        tools.target = self
        tools.action = #selector(toolChanged)

        let color = NSColorWell(style: .minimal)
        color.color = .systemRed
        color.target = self
        color.action = #selector(colorChanged(_:))
        color.widthAnchor.constraint(equalToConstant: 32).isActive = true
        color.heightAnchor.constraint(equalToConstant: 24).isActive = true
        color.toolTip = "Color"

        let width = NSPopUpButton(frame: .zero, pullsDown: false)
        width.addItems(withTitles: ["Thin", "Medium", "Thick"])
        width.selectItem(at: 1)
        width.target = self
        width.action = #selector(widthChanged(_:))
        width.toolTip = "Line width"

        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let bar = NSStackView(views: [
            tools,
            button("rotate.left", "Rotate left", #selector(rotateLeft)),
            button("rotate.right", "Rotate right", #selector(rotateRight)),
            color, width,
            button("arrow.uturn.backward", "Undo (⌘Z)", #selector(undo)),
            spacer, status,
            button("doc.on.doc", "Copy (⌘C)", #selector(copyNow)),
            button("folder", "Show in Finder", #selector(reveal)),
        ])
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)

        let content = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        canvas.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bar)
        content.addSubview(canvas)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            canvas.topAnchor.constraint(equalTo: bar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.initialFirstResponder = canvas
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: actions

    @objc private func toolChanged() { canvas.tool = ToolKind(rawValue: tools.selectedSegment) ?? .rectangle }
    @objc private func colorChanged(_ s: NSColorWell) { canvas.color = s.color }
    @objc private func widthChanged(_ s: NSPopUpButton) { canvas.lineWidth = [4, 8, 14][max(0, s.indexOfSelectedItem)] }
    @objc private func rotateLeft() { canvas.rotate(clockwise: false) }
    @objc private func rotateRight() { canvas.rotate(clockwise: true) }
    @objc private func undo() { canvas.undo() }
    @objc private func copyNow() { sync(force: true) }
    @objc private func reveal() {
        sync(force: true)
        if let url = fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    // MARK: keeping clipboard + file in step with the edits

    private func contentChanged() {
        dirty = true
        status.stringValue = "Editing…"
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.sync(force: false)
        }
    }

    private func sync(force: Bool) {
        syncTimer?.invalidate()
        guard dirty || force, let img = canvas.finalImage else { return }
        Output.copyToClipboard(img)
        if let url = fileURL { Output.write(img, to: url) }
        dirty = false
        status.stringValue = "Saved & copied ✓"
    }

    func windowWillClose(_ notification: Notification) {
        sync(force: false)
        onClose?(self)
    }
}
