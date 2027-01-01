import Foundation

/// A bug report or suggestion from Settings, or a crash report (CrashReport), as server/feedback/worker.js takes it. Only what's here is sent.
public struct Feedback: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case bug, idea, crash
        /// Checked by the server like the others, but not kept. For the simulator check in CI.
        case test
    }

    /// The server refuses more than this, in Unicode scalars like `length(of:)`.
    public static let characterLimit = 2_000

    public let kind: Kind
    public let message: String
    /// App version, iOS version and device model.
    public let app: String
    public let os: String
    public let device: String

    public init(kind: Kind, message: String, app: String, os: String, device: String) {
        self.kind = kind
        self.message = Self.trimmed(message)
        self.app = app
        self.os = os
        self.device = device
    }

    public static func trimmed(_ message: String) -> String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    public static func length(of message: String) -> Int { trimmed(message).unicodeScalars.count }
    public static func canSend(_ message: String) -> Bool { (1...characterLimit).contains(length(of: message)) }

    public enum Outcome: Equatable, Sendable { case sent, limitReached, failed }

    public static func outcome(status: Int) -> Outcome {
        switch status {
        case 200...299: return .sent
        case 429: return .limitReached
        default: return .failed
        }
    }
}
