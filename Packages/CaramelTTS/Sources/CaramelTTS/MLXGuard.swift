import Foundation
import MLX

/// Keeps MLX from closing the app. An MLX error normally ends the process, and iOS ends an app whose GPU work is still
/// running once it's in the background. Used by the engines that come without these checks (VoxCPM2).
public enum MLXGuard {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { "The voice model ran into a problem (\(message.prefix(160)))." }
    }

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var message: String?
        private var stop: (@Sendable () -> Void)?

        var failure: Failure? { lock.withLock { message.map(Failure.init) } }

        func fail(_ text: String) {
            let stop = lock.withLock { () -> (@Sendable () -> Void)? in
                if message == nil { message = text }
                return self.stop
            }
            stop?()
        }

        func onFailure(_ stop: @escaping @Sendable () -> Void) {
            let failed = lock.withLock { () -> Bool in
                self.stop = stop
                return message != nil
            }
            if failed { stop() }
        }
    }

    /// Runs `body`, turning an MLX error into a Swift one. The first error also cancels `body`, which has to check for
    /// that before it reads a result: after an error the arrays are empty, and reading one would crash the app.
    public static func run<R: Sendable>(_ body: @escaping @Sendable () async throws -> R) async throws -> R {
        let state = State()
        let work = start(state, body)
        state.onFailure { work.cancel() }
        let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
        if let failure = state.failure { throw failure }
        return try result.get()
    }

    /// The task keeps the error handler it was made under.
    private static func start<R: Sendable>(_ state: State, _ body: @escaping @Sendable () async throws -> R) -> Task<R, Error> {
        withErrorHandler({ state.fail($0) }) { Task { try await body() } }
    }

    /// MLX work made in `body` runs on the CPU, which iOS also allows in the background.
    public static func onCPU<R>(_ body: () async throws -> R) async rethrows -> R {
        try await Device.withDefaultDevice(.cpu, body)
    }

    /// Works the arrays out now, a few at a time, so it can be stopped in between. An MLX error is left for later: the
    /// array is then worked out at its first use.
    public static func evaluate(_ arrays: [MLXArray], progress: (Double) -> Void = { _ in }) throws {
        for start in stride(from: 0, to: arrays.count, by: 16) {
            try Task.checkCancellation()
            try? withError { eval(Array(arrays[start..<min(start + 16, arrays.count)])) }
            progress(Double(min(start + 16, arrays.count)) / Double(arrays.count))
        }
    }
}
