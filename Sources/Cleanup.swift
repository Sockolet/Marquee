import AppKit

struct StaleFile {
    let url: URL
    let size: Int64
}

/// Finds screenshots older than 30 days and moves them to the Trash (recoverable), on request.
enum Cleanup {
    static let maxAgeDays = 30
    private static let nextReminderKey = "nextCleanupReminder"

    /// Regular, non-hidden files directly in `directory` last modified more than `days` days ago.
    static func staleFiles(in directory: URL = Output.directory, olderThanDays days: Int = maxAgeDays,
                           now: Date = Date()) -> [StaleFile] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        return items.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true,
                  let modified = v.contentModificationDate, modified < cutoff else { return nil }
            return StaleFile(url: url, size: Int64(v.fileSize ?? 0))
        }.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    /// Moves the files to the Trash. Returns how many were moved.
    @discardableResult
    static func trash(_ files: [StaleFile]) -> Int {
        files.reduce(0) { count, f in
            (try? FileManager.default.trashItem(at: f.url, resultingItemURL: nil)) != nil ? count + 1 : count
        }
    }

    static func totalSize(_ files: [StaleFile]) -> String {
        ByteCountFormatter.string(fromByteCount: files.reduce(0) { $0 + $1.size }, countStyle: .file)
    }

    // MARK: reminder schedule

    private static let enabledKey = "cleanupRemindersEnabled"

    /// The automatic reminder is optional (on by default). The manual menu action always works.
    static var remindersEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// First ever launch: start the 30-day clock instead of nagging immediately.
    static func startScheduleIfNeeded() {
        if UserDefaults.standard.object(forKey: nextReminderKey) == nil { snooze(days: maxAgeDays) }
    }

    static var reminderIsDue: Bool {
        guard let next = UserDefaults.standard.object(forKey: nextReminderKey) as? Date else { return false }
        return Date() >= next
    }

    static func snooze(days: Int) {
        UserDefaults.standard.set(Date().addingTimeInterval(Double(days) * 86_400), forKey: nextReminderKey)
    }
}
