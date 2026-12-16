import Foundation

/// The text on the Speak screen, kept between launches (Application Support/Draft.txt).
enum Draft {
    private static var url: URL { AppPaths.applicationSupport.appendingPathComponent("Draft.txt") }

    static func load() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func save(_ text: String) async {
        let url = url
        await Task.detached(priority: .utility) {
            if text.isEmpty {
                try? FileManager.default.removeItem(at: url)
            } else {
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }.value
    }
}
