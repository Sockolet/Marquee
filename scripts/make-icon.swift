// Generates Resources/AppIcon.icns  ->  swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = CGFloat(px) / 1024            // everything below is designed on a 1024 grid

    // macOS icon grid: 824pt squircle centred in the 1024 canvas, with a soft drop shadow
    let body = NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let path = NSBezierPath(roundedRect: body, xRadius: 185 * u, yRadius: 185 * u)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * u
    shadow.shadowOffset = NSSize(width: 0, height: -12 * u)
    shadow.set()
    NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(calibratedRed: 0.28, green: 0.62, blue: 1.00, alpha: 1),
                        NSColor(calibratedRed: 0.42, green: 0.28, blue: 0.92, alpha: 1)])!.draw(in: path, angle: -60)

    // dashed selection marquee
    let box = body.insetBy(dx: 150 * u, dy: 150 * u)
    let marquee = NSBezierPath(roundedRect: box, xRadius: 28 * u, yRadius: 28 * u)
    marquee.lineWidth = 24 * u
    marquee.lineCapStyle = .round
    marquee.setLineDash([52 * u, 46 * u], count: 2, phase: 0)
    NSColor.white.withAlphaComponent(0.9).setStroke()
    marquee.stroke()

    // scissors
    let cfg = NSImage.SymbolConfiguration(pointSize: 330 * u, weight: .bold)
        .applying(.init(paletteColors: [.white]))
    if let sym = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let s = sym.size
        sym.draw(in: NSRect(x: body.midX - s.width / 2, y: body.midY - s.height / 2, width: s.width, height: s.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run(); p.waitUntilExit()
try render(1024).write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "icon-preview.png"))
print("wrote \(out.path) (exit \(p.terminationStatus)); preview at \(NSTemporaryDirectory())icon-preview.png")
