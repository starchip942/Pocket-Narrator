#if os(iOS)
import BackgroundTasks
#endif
import Foundation

/// Lets a long "save only" reading keep going after the person leaves the app (iOS 26+). The system shows the
/// progress in a Live Activity, where the person can also stop it. Older iOS versions fall back to the short
/// background time iOS gives every app, and the job simply pauses until the app is opened again.
@MainActor
final class BackgroundJob {
    static var isSupported: Bool {
        #if os(iOS)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }

    /// The running BGContinuedProcessingTask (typed loosely so this class works on iOS 18).
    private var task: AnyObject?
    private var title = ""
    private var onExpire: (() -> Void)?

    /// Starts tracking a job. Must be called right after the person tapped Play. Returns false if not available.
    func start(title: String, totalParts: Int, onExpire: @escaping () -> Void) -> Bool {
        #if os(macOS)
        return false // a Mac app simply keeps running in the background
        #else
        guard #available(iOS 26, *) else { return false }
        finish(success: false)
        // Registering an identifier the Info.plist doesn't allow crashes the app, so check first
        // (test copies such as the Swift Playgrounds one don't have the entry).
        let prefix = "\(Bundle.main.bundleIdentifier ?? "app").generation."
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard permitted.contains(prefix + "*") else { return false }
        let identifier = prefix + UUID().uuidString
        self.title = "Saving \u{201C}\(title)\u{201D}"
        self.onExpire = onExpire
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask, let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                task.progress.totalUnitCount = Int64(max(totalParts, 1))
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in self?.expired() }
                }
                self.task = task
            }
        }
        guard registered else { return false }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: self.title, subtitle: "Starting")
        request.strategy = .fail
        if BGTaskScheduler.supportedResources.contains(.gpu) {
            request.requiredResources = .gpu
        }
        do {
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            return false
        }
        #endif
    }

    func update(done: Int, total: Int) {
        #if os(iOS)
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask else { return }
        task.progress.totalUnitCount = Int64(max(total, 1))
        task.progress.completedUnitCount = Int64(done)
        task.updateTitle(title, subtitle: "Part \(min(done + 1, total)) of \(total)")
        #endif
    }

    func finish(success: Bool) {
        #if os(iOS)
        if #available(iOS 26, *), let task = task as? BGContinuedProcessingTask {
            task.setTaskCompleted(success: success)
        }
        #endif
        task = nil
        onExpire = nil
    }

    /// The person stopped it from the Live Activity, or the system needed the resources back.
    private func expired() {
        let handler = onExpire
        task = nil
        onExpire = nil
        handler?()
    }
}
