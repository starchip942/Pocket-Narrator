import Foundation

/// One file to download for a model variant.
public struct RemoteFile: Codable, Equatable, Sendable {
    /// Path inside the model folder, e.g. "kokoro_5s.mlmodelc/weights/weight.bin".
    public var path: String
    public var size: Int64
    /// Lowercase hex SHA-256, when the host provides it (Hugging Face does for large files).
    public var sha256: String?
    public var url: URL

    public init(path: String, size: Int64, sha256: String?, url: URL) {
        self.path = path
        self.size = size
        self.sha256 = sha256
        self.url = url
    }
}

/// Which files make up each downloadable variant, and where they come from.
public struct RemoteSource: Equatable, Sendable {
    public var repo: String
    /// Pinned commit, so every user gets the exact files we tested.
    public var revision: String
    /// Glob patterns ("*" also matches "/").
    public var patterns: [String]

    public init(repo: String, revision: String, patterns: [String]) {
        self.repo = repo
        self.revision = revision
        self.patterns = patterns
    }

    public var listingURL: URL {
        URL(string: "https://huggingface.co/api/models/\(repo)/revision/\(revision)?blobs=true")!
    }

    public func fileURL(_ path: String) -> URL {
        let escaped = path.split(separator: "/").map {
            String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        return URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(escaped)")!
    }

    /// Parse a Hugging Face model listing (`?blobs=true`) into the files we need.
    public func files(fromListing data: Data) throws -> [RemoteFile] {
        struct Listing: Decodable {
            struct Sibling: Decodable {
                struct LFS: Decodable { let sha256: String? }
                let rfilename: String
                let size: Int64?
                let lfs: LFS?
            }
            let siblings: [Sibling]
        }
        let listing = try JSONDecoder().decode(Listing.self, from: data)
        return listing.siblings
            .filter { Glob.matchesAny($0.rfilename, patterns) }
            .map { RemoteFile(path: $0.rfilename, size: $0.size ?? 0, sha256: $0.lfs?.sha256, url: fileURL($0.rfilename)) }
            .sorted { $0.path < $1.path }
    }

    /// True when the repo asks people to accept terms before downloading ("gated": "auto"/"manual").
    /// Its file list is public, but every download fails without a signed-in, approved account.
    public static func isGated(listing data: Data) -> Bool {
        guard let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if let flag = doc["gated"] as? Bool { return flag }
        if let mode = doc["gated"] as? String { return !mode.isEmpty && mode != "false" }
        return false
    }

    /// Where each downloadable variant's files live (spec §8). Swap these for our own host later.
    public static func forVariant(_ variant: ModelVariant) -> RemoteSource? {
        switch (variant.model, variant.precision) {
        case (.kokoro, .int8):
            return RemoteSource(
                repo: "csukuangfj/kokoro-int8-multi-lang-v1_0", revision: "57adb37fc0e8d4bd430cfc1b8f8c2294945b9af2",
                patterns: ["model.int8.onnx"] + kokoroPatterns)
        case (.kokoro, .fp32):
            return RemoteSource(
                repo: "csukuangfj/kokoro-multi-lang-v1_0", revision: "f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b",
                patterns: ["model.onnx"] + kokoroPatterns)
        case (.kokoro, .fp16):
            // Normally bundled; developer builds made without the bundled copy get the original FP32 file.
            return RemoteSource(
                repo: "csukuangfj/kokoro-multi-lang-v1_0", revision: "f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b",
                patterns: ["model.onnx"] + kokoroPatterns)
        case (.zonos3Mini, .int8):
            return RemoteSource(
                repo: "HydroLabs/ZONOS3-Mini-swift-q8", revision: "353539df494a6f37ad55a07d143861689697faf2",
                patterns: ["config.json", "tokenizer.json", "voices.json", "lm/*", "codec/*", "speaker_encoder/*"])
        case (.voxcpm2, .int8):
            return RemoteSource(
                repo: "aufklarer/VoxCPM2-MLX-int8", revision: "471a37b830ccf5e23fdb4c822649ec7c3b7320b4",
                patterns: voxcpm2Patterns)
        case (.voxcpm2, .fp16):
            // The repo also has the same weights split in two (model-0000N.safetensors). The engine loads every
            // .safetensors file in the folder, so only the single-file copy is downloaded.
            return RemoteSource(
                repo: "aufklarer/VoxCPM2-MLX-bf16", revision: "6ab24e43c00cb54e129ef93b77edbb8e33190a65",
                patterns: voxcpm2Patterns)
        default:
            return nil
        }
    }

    static let voxcpm2Patterns = [
        "config.json", "model.safetensors", "tokenizer.json", "tokenizer_config.json", "special_tokens_map.json",
    ]

    /// Kokoro's voices and sound list. The word guesser always comes from the bundled copy.
    static let kokoroPatterns = ["voices.bin", "tokens.txt", "LICENSE"]
}

/// Minimal glob: "*" matches any run of characters (including "/"), "?" one character.
public enum Glob {
    public static func matchesAny(_ name: String, _ patterns: [String]) -> Bool {
        patterns.contains { matches(name, $0) }
    }

    public static func matches(_ name: String, _ pattern: String) -> Bool {
        let s = Array(name), p = Array(pattern)
        var si = 0, pi = 0, star = -1, mark = 0
        while si < s.count {
            if pi < p.count, p[pi] == "?" || p[pi] == s[si] {
                si += 1; pi += 1
            } else if pi < p.count, p[pi] == "*" {
                star = pi; mark = si; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; si = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}

/// Download progress across many files, by bytes.
public struct DownloadProgress: Equatable, Sendable {
    public var totalBytes: Int64
    public var completedBytes: Int64

    public init(totalBytes: Int64, completedBytes: Int64 = 0) {
        self.totalBytes = totalBytes
        self.completedBytes = completedBytes
    }

    public var fraction: Double {
        totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0
    }

    /// "120 MB of 1.3 GB".
    public var label: String {
        "\(SizeFormatter.string(fromBytes: completedBytes)) of \(SizeFormatter.string(fromBytes: totalBytes))"
    }
}
