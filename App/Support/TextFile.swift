import Foundation
import PDFKit
import SwiftUI
import TTSCore

/// Opens a text, RTF or PDF file for the text box. Call off the main thread: a big PDF takes a while.
enum TextFile {
    /// About twenty hours of speech. More than this makes the text box, and with it the app, unusably slow.
    static let maxCharacters = 1_000_000
    static let maxBytes = 20_000_000

    enum Problem: LocalizedError {
        case empty, scan, tooBig, tooLong
        var errorDescription: String? {
            switch self {
            case .empty: return "There's no text in this file."
            case .scan: return "This PDF has no selectable text. It may be a scan."
            case .tooBig: return "This file is larger than \(SizeFormatter.string(fromBytes: Int64(maxBytes)))."
            case .tooLong: return "This text is longer than \(maxCharacters.formatted()) characters. Split it into parts."
            }
        }
    }

    static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let kind = url.pathExtension.lowercased()
        let text: String
        if kind == "pdf" {
            // A PDF's size says little about its text (pictures), so its text is counted page by page.
            guard let document = PDFDocument(url: url) else { throw CocoaError(.fileReadCorruptFile) }
            var pages = ""
            for index in 0..<document.pageCount {
                try autoreleasepool {
                    if let page = document.page(at: index)?.string { pages += page + "\n" }
                    if pages.utf8.count > maxCharacters * 4 { throw Problem.tooLong }
                }
            }
            if isBlank(pages) { throw Problem.scan }
            text = pages
        } else {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if size > maxBytes { throw Problem.tooBig }
            text = kind == "rtf"
                ? try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                         documentAttributes: nil).string
                : try plainText(url)
            if isBlank(text) { throw Problem.empty }
        }
        if text.count > maxCharacters { throw Problem.tooLong }
        return text
    }

    private static func isBlank(_ text: String) -> Bool { !text.contains { !$0.isWhitespace } }

    /// Plain text in whatever encoding it was saved in: UTF-8 first, then what the file says it is
    /// (UTF-16 with a byte-order mark), then Windows Latin-1 (old Notepad files).
    private static func plainText(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        var detected = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &detected) { return text }
        if let latin = String(data: data, encoding: .windowsCP1252) { return latin }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
}
