import AppKit

private let keyNames: [Int: String] = [
    105: "F13 (Print Screen on most keyboards)", 107: "F14 (Scroll Lock)", 113: "F15 (Pause)",
    106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
    101: "F9", 109: "F10", 103: "F11", 111: "F12",
    1: "S", 20: "3", 21: "4", 23: "5",
]

/// Press any key and see exactly what macOS receives, then bind it with one click.
final class KeyDetectorController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let label = NSTextField(wrappingLabelWithString: "Press your snapshot key now…")
    private let useButton = NSButton(title: "Use this key as a screenshot trigger", target: nil, action: nil)
    private var last: RawKey?
    var onUse: ((Binding) -> Void)?
    var onClose: (() -> Void)?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 170),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Key Detector"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating

        label.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        useButton.target = self
        useButton.action = #selector(use)
        useButton.isEnabled = false
        let hint = NSTextField(wrappingLabelWithString: "Keys are passed through while this window is open. If nothing appears when you press your key, it is handled by the keyboard itself and macOS never sees it.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [label, useButton, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
    }

    func show() {
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func report(_ key: RawKey) {
        last = key
        let mods = Binding.modifierNames(from: key.flags.intersection(Config.relevantMask))
        let name = key.system ? "media/system key" : (keyNames[key.keyCode] ?? "?")
        label.stringValue = """
        \(key.system ? "System key" : "Key code"): \(key.keyCode)
        Name: \(name)
        Modifiers: \(mods.isEmpty ? "none" : mods.joined(separator: " + "))
        """
        useButton.isEnabled = true
    }

    @objc private func use() {
        guard let k = last else { return }
        let b = Binding(keyCode: k.keyCode,
                        modifiers: Binding.modifierNames(from: k.flags.intersection(Config.relevantMask)),
                        system: k.system ? true : nil)
        onUse?(b)
        label.stringValue += "\n\n✓ Added. This key now takes screenshots."
        useButton.isEnabled = false
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}
