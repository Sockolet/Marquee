import AppKit
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private let hotkeys = HotkeyManager()
    private let overlay = SelectionCoordinator()
    private var editors: [EditorController] = []
    private var detector: KeyDetectorController?
    private var capturing = false
    private var retryTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Notifier.requestAuthorization()
        Output.ensureDirectory()
        setupStatusItem()
        setupMainMenu()
        NSApp.applicationIconImage = Self.makeIcon()

        hotkeys.onTrigger = { [weak self] in self?.startCapture() }
        if !hotkeys.start() {
            HotkeyManager.requestPermissions()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { return }
                if self.hotkeys.start() { t.invalidate() }
            }
        }
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    }

    // MARK: Dock / Cmd+Tab presence

    /// Menu-bar-only while idle; a regular app (Dock icon + Cmd+Tab entry) while any window is open.
    private func updateActivationPolicy() {
        let wantsRegular = !editors.isEmpty || detector != nil
        let policy: NSApplication.ActivationPolicy = wantsRegular ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if wantsRegular { NSApp.activate(ignoringOtherApps: true) }
    }

    private func setupMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Snipping Tool", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = winMenu
        main.addItem(winItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = winMenu
    }

    private static func makeIcon() -> NSImage {
        let size = NSSize(width: 512, height: 512)
        return NSImage(size: size, flipped: false) { rect in
            let bg = NSBezierPath(roundedRect: rect.insetBy(dx: 40, dy: 40), xRadius: 100, yRadius: 100)
            NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.95, alpha: 1),
                       ending: NSColor(calibratedRed: 0.40, green: 0.25, blue: 0.85, alpha: 1))?.draw(in: bg, angle: -90)
            if let sym = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 260, weight: .regular)) {
                let tinted = NSImage(size: sym.size, flipped: false) { r in
                    sym.draw(in: r); NSColor.white.set(); r.fill(using: .sourceAtop); return true
                }
                let o = NSPoint(x: (rect.width - tinted.size.width) / 2, y: (rect.height - tinted.size.height) / 2)
                tinted.draw(at: o, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
    }

    // MARK: menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snipping Tool")
            if b.image == nil { b.title = "✂︎" }
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = NSMenuItem(title: hotkeys.isActive ? "Shortcuts active" : "⚠︎ Shortcuts inactive — grant Accessibility / Input Monitoring",
                               action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(.separator())
        menu.addItem(item("Take Screenshot", #selector(menuCapture)))
        menu.addItem(item("Open Screenshots Folder", #selector(openFolder)))
        menu.addItem(.separator())
        menu.addItem(item("Key Detector…", #selector(openDetector)))
        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        let perms = NSMenu()
        perms.addItem(item("Request all permissions now", #selector(requestAllPermissions)))
        perms.addItem(.separator())
        perms.addItem(item("Accessibility…", #selector(openAccessibility)))
        perms.addItem(item("Input Monitoring…", #selector(openInputMonitoring)))
        perms.addItem(item("Screen Recording…", #selector(openScreenRecording)))
        let permsItem = NSMenuItem(title: "Permissions", action: nil, keyEquivalent: "")
        permsItem.submenu = perms
        menu.addItem(permsItem)
        menu.addItem(.separator())
        menu.addItem(item("Quit Snipping Tool", #selector(quit)))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    @objc private func menuCapture() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.startCapture() }
    }
    @objc private func openFolder() { Output.ensureDirectory(); NSWorkspace.shared.open(Output.directory) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Could not change Launch at Login", error.localizedDescription)
        }
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
    @objc private func requestAllPermissions() {
        NSApp.activate(ignoringOtherApps: true)
        HotkeyManager.requestPermissions()          // Accessibility + Input Monitoring
        _ = CGRequestScreenCaptureAccess()          // Screen Recording
    }
    @objc private func openAccessibility() { openSettings("Privacy_Accessibility") }
    @objc private func openInputMonitoring() { openSettings("Privacy_ListenEvent") }
    @objc private func openScreenRecording() { openSettings("Privacy_ScreenCapture") }

    // MARK: key detector

    @objc private func openDetector() {
        if let d = detector { d.show(); return }
        let d = KeyDetectorController()
        d.onUse = { [weak self] binding in
            self?.hotkeys.add(binding)
        }
        d.onClose = { [weak self] in
            self?.hotkeys.onRawEvent = nil
            self?.detector = nil
            self?.updateActivationPolicy()
        }
        hotkeys.onRawEvent = { [weak d] key in d?.report(key) }
        detector = d
        updateActivationPolicy()
        d.show()
    }

    // MARK: capture flow

    private func startCapture() {
        guard !capturing else { return }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            let a = NSAlert()
            a.messageText = "Screen Recording permission needed"
            a.informativeText = "Enable Snipping Tool under System Settings → Privacy & Security → Screen Recording, then quit and reopen the app."
            a.addButton(withTitle: "Open Settings")
            a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() == .alertFirstButtonReturn { openScreenRecording() }
            return
        }
        capturing = true
        Task { @MainActor in
            do {
                let shots = try await ScreenGrabber.captureAll()
                guard !shots.isEmpty else { throw NSError(domain: "SnippingTool", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "No display could be captured."]) }
                overlay.begin(shots) { [weak self] image in
                    self?.capturing = false
                    if let image { self?.finish(image) }
                }
            } catch {
                capturing = false
                alert("Screenshot failed", error.localizedDescription)
            }
        }
    }

    private func finish(_ image: CGImage) {
        Output.copyToClipboard(image)
        let url = Output.save(image)
        Notifier.post(image: image, savedTo: url)

        let editor = EditorController(image: image, fileURL: url)
        editor.onClose = { [weak self] e in
            self?.editors.removeAll { $0 === e }
            self?.updateActivationPolicy()
        }
        // No stale screenshots: the new capture replaces any editor still open. The old image was
        // already saved when it was taken (and pending edits are flushed on close), so no prompt.
        // The new window is shown first so the app never drops out of the Dock/Cmd+Tab in between.
        let stale = editors
        editors.append(editor)
        updateActivationPolicy()
        editor.show()
        stale.forEach { $0.window.close() }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    // Show notification banners even though the editor window makes us the active app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}
