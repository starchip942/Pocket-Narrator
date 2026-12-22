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
    /// Fingerprint of what this was made from (text, voice, quality, speed). The same one again means the same reading.
    public var recipe: String?

    /// The model name to show for this recording.
    public var modelLabel: String { importedName ?? model.displayName }

    public init(id: UUID = UUID(), createdAt: Date = Date(), model: ModelID, voice: String, precision: Precision,
                fileName: String, characterCount: Int, durationSeconds: Double, title: String, isComplete: Bool,
                importedName: String? = nil, recipe: String? = nil) {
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
        self.recipe = recipe
    }

    /// Reads entries from other versions of the app too: a model or quality this version doesn't know keeps its
    /// recording in the Library (under the name it had). Only the audio file's name is required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fileName = try c.decode(String.self, forKey: .fileName)
        // Plain names only: this is joined to the recordings folder, for playing and deleting.
        guard ImportPaths.isSafeRelative(fileName), !fileName.contains("/") else {
            throw DecodingError.dataCorruptedError(forKey: .fileName, in: c, debugDescription: "Not a file name")
        }
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
        let modelName = (try? c.decode(String.self, forKey: .model)) ?? ""
        let known = ModelID(rawValue: modelName)
        model = known ?? .kokoro
        voice = (try? c.decode(String.self, forKey: .voice)) ?? ""
        precision = (try? c.decode(Precision.self, forKey: .precision)) ?? .fp32
        characterCount = (try? c.decode(Int.self, forKey: .characterCount)) ?? 0
        durationSeconds = (try? c.decode(Double.self, forKey: .durationSeconds)) ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? "Untitled"
        isComplete = (try? c.decode(Bool.self, forKey: .isComplete)) ?? true
        importedName = (try? c.decodeIfPresent(String.self, forKey: .importedName)) ?? (known == nil ? modelName : nil)
        recipe = try? c.decodeIfPresent(String.self, forKey: .recipe)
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
        let s = seconds.isFinite ? Int(min(max(0, seconds.rounded()), 1e9)) : 0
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

    private enum CodingKeys: String, CodingKey { case records }

    /// One damaged entry doesn't take the others with it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        records = try c.decode([Lossy<GenerationRecord>].self, forKey: .records).compactMap(\.value)
    }

    /// Newest first.
    public var sorted: [GenerationRecord] {
        records.sorted { $0.createdAt > $1.createdAt }
    }

    /// The newest complete reading made from exactly this, if there is one.
    public func finished(recipe: String) -> GenerationRecord? {
        records.filter { $0.isComplete && $0.recipe == recipe }.max { $0.createdAt < $1.createdAt }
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

/// Decodes to nil instead of failing, so one bad entry in a list can be skipped.
public struct Lossy<Value: Decodable>: Decodable {
    public let value: Value?
    public init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

public enum SafeFile {
    /// Call before replacing a saved list. If the file there can't be read as that list, a copy is kept beside it
    /// ("Name.json.unreadable"), so whatever was in it isn't lost for good.
    public static func keepIfUnreadable<T: Decodable>(_ url: URL, as type: T.Type, decoder: JSONDecoder = JSONDecoder()) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        if let data = try? Data(contentsOf: url), (try? decoder.decode(type, from: data)) != nil { return }
        let copy = url.appendingPathExtension("unreadable")
        guard !fm.fileExists(atPath: copy.path) else { return }
        try? fm.copyItem(at: url, to: copy)
    }
}
