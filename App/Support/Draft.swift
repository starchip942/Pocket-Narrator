import Foundation

/// The text on the Speak screen, kept between launches (AppPaths.draft).
@MainActor
enum Draft {
    /// Longer texts aren't kept: opening the app with one could freeze it, every time.
    nonisolated static let maxBytes = 8_000_000
    /// The latest text, for a screen that's rebuilt before the file is written (the Mac's sidebar).
    private static var latest: String?

    static func load() -> String {
        if let latest { return latest }
        let url = AppPaths.draft
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
        guard size <= maxBytes else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func save(_ text: String) async {
        guard text != latest else { return }
        latest = text
        let url = AppPaths.draft
        await Task.detached(priority: .utility) {
            if text.isEmpty || text.utf8.count > maxBytes {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }.value
    }
}
