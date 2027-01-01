import Foundation

/// The crash report people can send after a crash: what iOS (MetricKit) says about it, as short plain text.
/// Only what's listed here goes in. The rest is left out on purpose, such as the message of an Objective-C exception,
/// which could quote someone's text.
public enum CrashReport {
    /// Like `LIMITS.crashCharacters` in server/feedback/worker.js.
    public static let characterLimit = 12_000
    static let frameLimit = 100

    /// `callStackTree` is the JSON of MetricKit's MXCallStackTree.
    public static func text(reasons: [(name: String, value: String?)], callStackTree: Data) -> String {
        var lines = reasons.compactMap { reason in reason.value.map { "\(reason.name): \($0)" } }
        let frames = crashedThread(callStackTree)
        if frames.isEmpty {
            // Foundation refuses JSON nested this deep, which is what endless recursion looks like.
            lines.append("No readable call stack (\(callStackTree.count) bytes)")
        } else {
            // scripts/symbolicate.py turns "binary + offset" into function names, with the symbols of the build
            // whose UUID this is.
            var seen = Set<String>()
            for frame in frames where seen.insert(frame.binary).inserted { lines.append("Binary: \(frame.binary) \(frame.uuid)") }
            lines += frames.enumerated().map { "\($0.offset) \($0.element.binary) + \($0.element.offset)" }
        }
        return String(lines.joined(separator: "\n").prefix(characterLimit))
    }

    struct Frame: Equatable {
        var binary: String
        var uuid: String
        var offset: Int
    }

    /// The thread that crashed, innermost call first. Each frame holds its caller in "subFrames".
    static func crashedThread(_ tree: Data) -> [Frame] {
        guard let root = try? JSONSerialization.jsonObject(with: tree) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]],
              let stack = stacks.first(where: { $0["threadAttributed"] as? Bool == true }) ?? stacks.first else { return [] }
        var frames: [Frame] = []
        var next = (stack["callStackRootFrames"] as? [[String: Any]])?.first
        while let frame = next, frames.count < frameLimit {
            frames.append(Frame(binary: frame["binaryName"] as? String ?? "?", uuid: frame["binaryUUID"] as? String ?? "?",
                                offset: (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue ?? 0))
            next = (frame["subFrames"] as? [[String: Any]])?.first
        }
        return frames
    }
}
