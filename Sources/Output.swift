import AppKit
import UserNotifications

enum Output {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures/Screenshots", isDirectory: true)
    }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func copyToClipboard(_ image: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = pngData(image) { pb.setData(png, forType: .png) }
        let rep = NSBitmapImageRep(cgImage: image)
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }

    /// Saves as "Screenshot 2026-12-17 at 14.03.22.png", never overwriting an existing file.
    static func save(_ image: CGImage) -> URL? {
        ensureDirectory()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Screenshot \(f.string(from: Date()))"
        var url = directory.appendingPathComponent("\(base).png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base) (\(n)).png")
            n += 1
        }
        return write(image, to: url) ? url : nil
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL) -> Bool {
        guard let data = pngData(image) else { return false }
        do { try data.write(to: url, options: .atomic); return true } catch { return false }
    }
}

enum Notifier {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    static func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func post(image: CGImage, savedTo url: URL?) {
        let content = UNMutableNotificationContent()
        content.title = "Screenshot copied & saved"
        content.body = url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Could not save the file"

        // The system takes ownership of attachment files, so hand it a throwaway copy.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("snip-\(UUID().uuidString).png")
        if Output.write(image, to: tmp),
           let att = try? UNNotificationAttachment(identifier: "shot", url: tmp, options: nil) {
            content.attachments = [att]
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
