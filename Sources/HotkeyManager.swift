import AppKit
import ApplicationServices

struct RawKey {
    var keyCode: Int
    var flags: CGEventFlags
    var system: Bool
}

/// Global key capture through a CGEventTap. Because the tap is *active* (not listen-only)
/// and sits at the HID level, matched events are swallowed and never reach macOS,
/// which is what overrides the built-in screenshot shortcuts.
final class HotkeyManager {
    var onTrigger: (() -> Void)?
    /// When set (Key Detector open), every key is reported here and nothing is swallowed.
    var onRawEvent: ((RawKey) -> Void)?

    private(set) var config = Config.load()
    private var tap: CFMachPort?
    private var swallowedKeyUps = Set<Int>()
    private var swallowedSystemUps = Set<Int>()

    var isActive: Bool { tap != nil }

    func reloadConfig() { config = Config.load() }

    func add(_ binding: Binding) {
        // Compare by meaning, not by the order the modifiers happen to be listed in.
        guard !config.bindings.contains(where: {
            $0.keyCode == binding.keyCode && $0.mask == binding.mask && ($0.system ?? false) == (binding.system ?? false)
        }) else { return }
        config.bindings.append(binding)
        config.save()
    }

    /// Returns false when the OS has not (yet) granted the needed permission.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let systemDefined: CGEventType = CGEventType(rawValue: 14)!  // NX_SYSDEFINED
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
                              | (1 << CGEventType.keyUp.rawValue)
                              | (1 << systemDefined.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let mgr = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
            return mgr.handle(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    static func requestPermissions() {
        let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
    }

    private func match(code: Int, flags: CGEventFlags, system: Bool) -> Bool {
        let pressed = flags.intersection(Config.relevantMask)
        return config.bindings.contains {
            ($0.system ?? false) == system && $0.keyCode == code && $0.mask == pressed
        }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let passThrough = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return passThrough

        case .keyDown:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if let raw = onRawEvent {
                raw(RawKey(keyCode: code, flags: event.flags, system: false))
                return passThrough
            }
            if match(code: code, flags: event.flags, system: false) {
                swallowedKeyUps.insert(code)
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                if !isRepeat { DispatchQueue.main.async { self.onTrigger?() } }
                return nil
            }
            return passThrough

        case .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if swallowedKeyUps.remove(code) != nil { return nil }
            return passThrough

        default:
            // NX_SYSDEFINED: media / auxiliary keys (some "screenshot" keys use these)
            guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
                return passThrough
            }
            let data1 = ns.data1
            let auxCode = (data1 & 0xFFFF0000) >> 16
            let isDown = ((data1 & 0xFF00) >> 8) == 0xA
            if let raw = onRawEvent {
                if isDown { raw(RawKey(keyCode: auxCode, flags: event.flags, system: true)) }
                return passThrough
            }
            if match(code: auxCode, flags: event.flags, system: true) {
                if isDown {
                    swallowedSystemUps.insert(auxCode)
                    DispatchQueue.main.async { self.onTrigger?() }
                    return nil
                } else if swallowedSystemUps.remove(auxCode) != nil {
                    return nil
                }
            }
            return passThrough
        }
    }
}
