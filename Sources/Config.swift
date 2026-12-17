import Foundation
import CoreGraphics

/// One trigger for the snipping tool.
/// `system == true` means an auxiliary/media-style key (NX_SYSDEFINED event) and `keyCode` is its aux code.
struct Binding: Codable, Equatable {
    var keyCode: Int
    var modifiers: [String]          // any of: cmd, shift, ctrl, opt
    var system: Bool?

    var mask: CGEventFlags {
        var f = CGEventFlags()
        for m in modifiers {
            switch m {
            case "cmd":   f.insert(.maskCommand)
            case "shift": f.insert(.maskShift)
            case "ctrl":  f.insert(.maskControl)
            case "opt":   f.insert(.maskAlternate)
            default: break
            }
        }
        return f
    }

    static func modifierNames(from flags: CGEventFlags) -> [String] {
        var out: [String] = []
        if flags.contains(.maskControl)   { out.append("ctrl") }
        if flags.contains(.maskAlternate) { out.append("opt") }
        if flags.contains(.maskShift)     { out.append("shift") }
        if flags.contains(.maskCommand)   { out.append("cmd") }
        return out
    }
}

struct Config: Codable {
    var bindings: [Binding]

    static let relevantMask: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate]

    /// Cmd+Shift+S, the F13 key (what most "Print Screen" keys send on a Mac),
    /// and the stock macOS shortcuts Cmd+Shift+3/4/5 so they get taken over too.
    static let defaults = Config(bindings: [
        Binding(keyCode: 1,   modifiers: ["cmd", "shift"], system: nil),   // S
        Binding(keyCode: 105, modifiers: [],               system: nil),   // F13 / Print Screen
        Binding(keyCode: 20,  modifiers: ["cmd", "shift"], system: nil),   // 3
        Binding(keyCode: 21,  modifiers: ["cmd", "shift"], system: nil),   // 4
        Binding(keyCode: 23,  modifiers: ["cmd", "shift"], system: nil),   // 5
    ])

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SnippingTool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }

    static func load() -> Config {
        if let data = try? Data(contentsOf: fileURL),
           let cfg = try? JSONDecoder().decode(Config.self, from: data) {
            return cfg
        }
        defaults.save()
        return defaults
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(self) {
            try? data.write(to: Config.fileURL, options: .atomic)
        }
    }
}
