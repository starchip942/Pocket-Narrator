import Foundation

// MARK: - Checking a Piper voice's files before sherpa-onnx opens them
//
// sherpa-onnx ends the whole app (`_Exit`) when a model lacks the metadata it wants or its sound list has a line it
// can't read, and an onnxruntime error while speaking can't be caught from Swift. So everything it insists on is
// checked here first, when a voice is imported and again when it's loaded, and a bad file becomes a normal message.

/// The few facts about an .onnx file needed to know that sherpa-onnx can run it as a Piper voice.
struct ONNXSummary: Equatable {
    struct Input: Equatable {
        var name: String
        /// ONNX element type: 1 = float, 7 = int64.
        var type: Int
    }

    /// Every value given for a key (a converted voice can have the same key twice).
    var metadata: [String: [String]] = [:]
    /// The graph's real inputs, in order (weights that older files also list as inputs are left out).
    var inputs: [Input] = []
    /// Rows in the table of sounds and in the table of speakers, when the weights are named as Piper names them.
    var soundRows: Int?
    var speakerRows: Int?

    /// Reads the file's outline without loading its weights. Nil when it isn't a readable ONNX model.
    static func read(_ url: URL) -> ONNXSummary? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> ONNXSummary? {
        data.withUnsafeBytes { raw -> ONNXSummary? in
            var out = ONNXSummary()
            var listed: [Input] = []
            var weights = Set<String>()
            var sawGraph = false
            let whole = ProtoReader(raw)
            let ok = whole.forEach { field, value in
                switch (field, value) {
                case (7, .bytes(let graph)): // ModelProto.graph
                    sawGraph = true
                    return graph.forEach { field, value in
                        guard case .bytes(let item) = value else { return true }
                        if field == 5 { // initializer
                            guard let (name, rows) = tensor(item) else { return false }
                            weights.insert(name)
                            if name.hasPrefix("enc_p.emb.weight"), let rows { out.soundRows = rows }
                            if name.hasPrefix("emb_g.weight"), let rows { out.speakerRows = rows }
                        } else if field == 11 { // input
                            guard let input = valueInfo(item) else { return false }
                            listed.append(input)
                        }
                        return true
                    }
                case (14, .bytes(let entry)): // ModelProto.metadata_props
                    var key = "", text = ""
                    guard entry.forEach({ field, value in
                        if case .bytes(let b) = value {
                            if field == 1 { key = b.string } else if field == 2 { text = b.string }
                        }
                        return true
                    }) else { return false }
                    out.metadata[key, default: []].append(text)
                    return true
                default:
                    return true
                }
            }
            guard ok, sawGraph else { return nil }
            out.inputs = listed.filter { !weights.contains($0.name) }
            return out
        }
    }

    /// A weight's name and its first dimension.
    private static func tensor(_ item: ProtoReader) -> (String, Int?)? {
        var name = ""
        var rows: Int?
        let ok = item.forEach { field, value in
            switch (field, value) {
            case (1, .varint(let v)): if rows == nil { rows = Int(clamping: v) }
            case (1, .bytes(let packed)): if rows == nil { rows = packed.firstVarint.map { Int(clamping: $0) } }
            case (8, .bytes(let b)): name = b.string
            default: break
            }
            return true
        }
        return ok ? (name, rows) : nil
    }

    private static func valueInfo(_ item: ProtoReader) -> Input? {
        var input = Input(name: "", type: 0)
        let ok = item.forEach { field, value in
            guard case .bytes(let b) = value else { return true }
            if field == 1 { input.name = b.string }
            if field == 2 { // type → tensor_type → elem_type
                return b.forEach { field, value in
                    guard field == 1, case .bytes(let tensor) = value else { return true }
                    return tensor.forEach { field, value in
                        if field == 1, case .varint(let v) = value { input.type = Int(clamping: v) }
                        return true
                    }
                }
            }
            return true
        }
        return ok ? input : nil
    }
}

/// Walks the fields of one protobuf message in place. Every length is checked against the bytes that are there.
struct ProtoReader {
    enum Value {
        case varint(UInt64)
        case bytes(ProtoReader)
        case fixed
    }

    private let raw: UnsafeRawBufferPointer

    init(_ raw: UnsafeRawBufferPointer) { self.raw = raw }

    var string: String { String(decoding: raw, as: UTF8.self) }
    var firstVarint: UInt64? { var i = 0; return varint(&i) }

    /// Calls `body` for each field until it returns false. Returns false if it did, or if the message is damaged.
    func forEach(_ body: (_ field: Int, _ value: Value) -> Bool) -> Bool {
        var i = 0
        while i < raw.count {
            guard let tag = varint(&i), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return false }
            let value: Value
            switch tag & 7 {
            case 0:
                guard let v = varint(&i) else { return false }
                value = .varint(v)
            case 1:
                guard raw.count - i >= 8 else { return false }
                i += 8
                value = .fixed
            case 2:
                guard let length = varint(&i), length <= UInt64(raw.count - i) else { return false }
                let end = i + Int(length)
                value = .bytes(ProtoReader(UnsafeRawBufferPointer(rebasing: raw[i..<end])))
                i = end
            case 5:
                guard raw.count - i >= 4 else { return false }
                i += 4
                value = .fixed
            default:
                return false
            }
            if !body(Int(tag >> 3), value) { return false }
        }
        return true
    }

    private func varint(_ i: inout Int) -> UInt64? {
        var out: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 64, by: 7) {
            guard i < raw.count else { return nil }
            let byte = raw[i]
            i += 1
            out |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return out }
        }
        return nil
    }
}

public enum PiperFileCheck {
    /// Sample rates and speaker counts a real voice can have. Anything else is a damaged or made-up file.
    public static let sampleRates = 8_000...96_000
    public static let speakerCounts = 1...10_000

    /// Makes sure sherpa-onnx can open and run this voice, tidying its sound list if needed. Throws `ImportProblem`.
    public static func prepare(model: URL, tokens: URL) throws {
        guard let text = try? String(contentsOf: tokens, encoding: .utf8), let list = SoundList(text) else {
            throw ImportProblem.notPiperONNX
        }
        guard let summary = ONNXSummary.read(model), runs(summary, sounds: list) else { throw ImportProblem.notPiperONNX }
        if list.text != text { try list.text.write(to: tokens, atomically: true, encoding: .utf8) }
    }

    static func runs(_ model: ONNXSummary, sounds: SoundList) -> Bool {
        func all(_ key: String) -> [String] { model.metadata[key] ?? [] }
        func numbers(_ key: String) -> [Int]? {
            let values = all(key).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            return values.contains(where: { $0 == nil }) ? nil : values.compactMap { $0 }
        }
        guard let rates = numbers("sample_rate"), !rates.isEmpty, rates.allSatisfy(sampleRates.contains),
              let speakers = numbers("n_speakers"), !speakers.isEmpty,
              speakers.allSatisfy({ $0 == 0 || speakerCounts.contains($0) }) else { return false }
        for key in ["language", "comment"] {
            let values = all(key)
            if values.isEmpty || values.contains(where: \.isEmpty) { return false }
        }
        // Other VITS families need files and settings the app doesn't have.
        guard all("comment").allSatisfy({ $0.contains("piper") && !$0.contains("melo") }),
              all("frontend").allSatisfy(\.isEmpty) else { return false }
        for key in ["jieba", "has_g2pw"] where numbers(key)?.allSatisfy({ $0 == 0 }) != true { return false }
        for key in ["add_blank", "speaker_id", "version", "num_emotions", "blank_id", "bos_id", "eos_id", "use_eos_bos",
                    "pad_id"] where numbers(key)?.allSatisfy({ (0...Int(Int32.max)).contains($0) }) != true { return false }

        // The inputs Piper voices take: sounds, their count, three settings, and maybe a speaker and a language.
        let types = model.inputs.map(\.type)
        guard (3...5).contains(types.count), Array(types.prefix(3)) == [7, 7, 1] else { return false }
        if types.count >= 4, model.inputs[3] != .init(name: "sid", type: 7) { return false }
        if types.count == 5, model.inputs[4] != .init(name: "langid", type: 7) { return false }

        // A sound or speaker number past the end of its table stops the app while speaking.
        if let rows = model.soundRows, sounds.highestID >= rows { return false }
        if types.count >= 4, let rows = model.speakerRows, let most = speakers.max(), most > rows { return false }
        return true
    }
}

/// A Piper voice's tokens.txt ("symbol number" per line), keeping only the lines sherpa-onnx accepts.
struct SoundList {
    private(set) var entries: [(symbol: Unicode.Scalar, id: Int)] = []

    var highestID: Int { entries.map(\.id).max() ?? -1 }
    var text: String { entries.map { "\($0.symbol) \($0.id)\n" }.joined() }

    /// Nil when the list lacks the start, end and pause marks every Piper voice needs.
    init?(_ text: String) {
        for line in text.unicodeScalars.split(separator: "\n") {
            let fields = line.split(whereSeparator: Self.isBlank)
            if fields.count == 1, let id = Int(String(fields[0])) {
                add(" ", id) // the space sound: its line starts with the space itself
            } else if fields.count == 2, fields[0].count == 1, let symbol = fields[0].first, let id = Int(String(fields[1])) {
                add(symbol, id)
            }
        }
        guard hasMarks else { return nil }
    }

    init?(_ pairs: [(String, Int)]) {
        for (symbol, id) in pairs where symbol.unicodeScalars.count == 1 {
            guard let scalar = symbol.unicodeScalars.first, scalar == " " || !Self.isBlank(scalar) else { continue }
            add(scalar, id)
        }
        guard hasMarks else { return nil }
    }

    private var hasMarks: Bool { ["_", "^", "$"].allSatisfy { mark in entries.contains { $0.symbol == mark } } }

    /// The first line for a symbol counts: sherpa-onnx ends the app on a repeated one.
    private mutating func add(_ symbol: Unicode.Scalar, _ id: Int) {
        guard (0...Int(Int32.max)).contains(id), symbol != "\0", !entries.contains(where: { $0.symbol == symbol }) else { return }
        entries.append((symbol, id))
    }

    /// The characters C++ streams skip as spaces.
    private static func isBlank(_ s: Unicode.Scalar) -> Bool { s == " " || (0x09...0x0D).contains(s.value) }
}

/// Checks the downloaded English word list, so a cut-off file or an error page is never used as one.
public enum PiperLexicon {
    public static func isUsable(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 1_000_000,
              let text = String(data: data, encoding: .utf8) else { return false }
        var good = 0
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) where line.first != UInt8(ascii: "#") {
            if Substring(line).contains(" || ") { good += 1 }
            if good >= 50_000 { return true }
        }
        return false
    }
}
