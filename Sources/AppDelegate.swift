import AppKit
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private let hotkeys = HotkeyManager()
    private let overlay = SelectionCoordinator()
    private var editor: EditorController?     // single, reused editor window
    private var detector: KeyDetectorController?
    private var capturing = false
    private var retryTimer: Timer?
    private var showingCleanup = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Notifier.requestAuthorization()
        Output.ensureDirectory()
        setupStatusItem()
        setupMainMenu()

        hotkeys.onTrigger = { [weak self] in self?.startCapture() }
        if !hotkeys.start() {
            HotkeyManager.requestPermissions()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                guard let self else { return }
                if self.hotkeys.start() { t.invalidate() }
            }
        }
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }

        Cleanup.startScheduleIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.checkCleanupReminder() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkCleanupReminder() }
    }

    // MARK: stale-screenshot cleanup

    private func checkCleanupReminder() {
        guard Cleanup.remindersEnabled, Cleanup.reminderIsDue, !Cleanup.staleFiles().isEmpty else { return }
        presentCleanup(manual: false)
    }

    @objc private func toggleCleanupReminder() { Cleanup.remindersEnabled.toggle() }

    @objc private func menuCleanup() { presentCleanup(manual: true) }

    private func presentCleanup(manual: Bool) {
        guard !showingCleanup, !capturing else { return }
        let stale = Cleanup.staleFiles()
        if stale.isEmpty {
            if manual { alert("Nothing to clean up", "No files in ~/Pictures/Screenshots are older than \(Cleanup.maxAgeDays) days.") }
            return
        }
        showingCleanup = true
        defer { showingCleanup = false }

        let n = stale.count
        let a = NSAlert()
        a.messageText = "Time to clean up your screenshots"
        a.informativeText = "\(n) file\(n == 1 ? "" : "s") in ~/Pictures/Screenshots \(n == 1 ? "is" : "are") older than \(Cleanup.maxAgeDays) days (\(Cleanup.totalSize(stale))). They will be moved to the Trash, so you can still restore them."
        a.addButton(withTitle: "Move \(n) to Trash")
        a.addButton(withTitle: "Review in Finder")
        a.addButton(withTitle: "Not now")
        NSApp.activate(ignoringOtherApps: true)
        switch a.runModal() {
        case .alertFirstButtonReturn:
            let moved = Cleanup.trash(stale)
            Cleanup.snooze(days: Cleanup.maxAgeDays)
            Notifier.post(title: "Screenshots cleaned up", body: "Moved \(moved) file\(moved == 1 ? "" : "s") to the Trash.")
        case .alertSecondButtonReturn:
            NSWorkspace.shared.activateFileViewerSelecting(stale.map(\.url))   // selected, ready to review/delete
            Cleanup.snooze(days: 7)
        default:
            Cleanup.snooze(days: 1)
        }
    }

    // MARK: Dock / Cmd+Tab presence

    /// Menu-bar-only while idle; a regular app (Dock icon + Cmd+Tab entry) while any window is open.
    private func updateActivationPolicy() {
        let wantsRegular = editor != nil || detector != nil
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

    // MARK: menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "Snipping Tool")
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
        menu.addItem(item("Clean Up Old Screenshots…", #selector(menuCleanup)))
        menu.addItem(.separator())
        menu.addItem(item("Key Detector…", #selector(openDetector)))
        let remind = item("Remind Me to Clean Up Old Screenshots (every 30 days)", #selector(toggleCleanupReminder))
        remind.state = Cleanup.remindersEnabled ? .on : .off
        menu.addItem(remind)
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

        // One editor window, always showing the latest capture. The previous picture was already
        // saved when it was taken (pending edits are flushed in load), so no confirmation.
        if let editor {
            editor.load(image: image, fileURL: url)
            editor.show()
        } else {
            let e = EditorController(image: image, fileURL: url)
            e.onClose = { [weak self] _ in
                self?.editor = nil
                self?.updateActivationPolicy()
            }
            editor = e
            updateActivationPolicy()
            e.show()
        }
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
