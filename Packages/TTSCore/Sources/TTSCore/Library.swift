import Foundation

/// One finished (or partly finished) generation in the Library.
public struct GenerationRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var createdAt: Date
    public var model: ModelID
    public var voice: String
    public var precision: Precision
    /// File name inside the Generations folder (lossless .caf).
    public var fileName: String
    public var characterCount: Int
    public var durationSeconds: Double
    /// First words of the text, shown as the title.
    public var title: String
    /// False if the user stopped it before the end.
    public var isComplete: Bool
    /// Set when made with an imported model; shown instead of the built-in model's name.
    public var importedName: String?

    /// The model name to show for this recording.
    public var modelLabel: String { importedName ?? model.displayName }

    public init(id: UUID = UUID(), createdAt: Date = Date(), model: ModelID, voice: String, precision: Precision,
                fileName: String, characterCount: Int, durationSeconds: Double, title: String, isComplete: Bool,
                importedName: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.model = model
        self.voice = voice
        self.precision = precision
        self.fileName = fileName
        self.characterCount = characterCount
        self.durationSeconds = durationSeconds
        self.title = title
        self.isComplete = isComplete
        self.importedName = importedName
    }

    /// "Hi! This voice runs fully offline…" (about 60 characters, cut at a word).
    public static func makeTitle(from text: String, maxLength: Int = 60) -> String {
        let flat = TextChunker.collapseWhitespace(text.replacingAll("\n", with: " "))
        guard flat.count > maxLength else { return flat.isEmpty ? "Untitled" : flat }
        let prefix = flat.prefix(maxLength)
        let cut = prefix.lastIndex(of: " ").map { prefix[..<$0] } ?? prefix
        return String(cut) + "…"
    }

    /// "0:42", "12:05", "1:03:20".
    public static func formatDuration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(sec))" : "\(m):\(two(sec))"
    }
}

/// The Library index, saved as JSON next to the audio files.
public struct LibraryIndex: Codable, Equatable, Sendable {
    public var records: [GenerationRecord]

    public init(records: [GenerationRecord] = []) {
        self.records = records
    }

    /// Newest first.
    public var sorted: [GenerationRecord] {
        records.sorted { $0.createdAt > $1.createdAt }
    }

    public mutating func upsert(_ record: GenerationRecord) {
        if let i = records.firstIndex(where: { $0.id == record.id }) {
            records[i] = record
        } else {
            records.append(record)
        }
    }

    @discardableResult
    public mutating func remove(id: UUID) -> GenerationRecord? {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return nil }
        return records.remove(at: i)
    }

    public static func decode(_ data: Data) throws -> LibraryIndex {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LibraryIndex.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
