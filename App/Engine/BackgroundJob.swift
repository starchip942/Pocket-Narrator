import BackgroundTasks
import Foundation

/// Lets a long "save only" reading keep going after the person leaves the app (iOS 26+). The system shows the
/// progress in a Live Activity, where the person can also stop it. Older iOS versions fall back to the short
/// background time iOS gives every app, and the job simply pauses until the app is opened again.
@MainActor
final class BackgroundJob {
    static var isSupported: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    /// The running BGContinuedProcessingTask (typed loosely so this class works on iOS 18).
    private var task: AnyObject?
    /// The job being tracked. The system may start its task a little late, even after a short job is already done.
    private var identifier: String?
    private var wantsGPU = false
    private var title = ""
    /// Parts of the readings this job has already finished (queued texts share one job).
    private var partsBefore = 0
    private var parts = 0
    private var onExpire: (() -> Void)?

    /// True while the system lets this job use the GPU in the background.
    var hasGPU: Bool { wantsGPU && task != nil }

    /// A job that can't help a voice that needs the GPU.
    var isWithoutGPU: Bool { identifier != nil && !wantsGPU }

    /// Starts tracking a job. Must be called right after the person tapped Play. Returns false if not available.
    /// A job that's still running takes the next queued text along: a new one can't start in the background.
    /// `needsGPU`: the voice can't work without the GPU, so without that permission a background job is no use.
    func start(title: String, totalParts: Int, needsGPU: Bool, onExpire: @escaping () -> Void) -> Bool {
        guard #available(iOS 26, *) else { return false }
        if identifier != nil, wantsGPU || !needsGPU {
            partsBefore += parts
            parts = totalParts
            self.title = "Saving \u{201C}\(title)\u{201D}"
            self.onExpire = onExpire
            update(done: 0, total: totalParts)
            return true
        }
        finish(success: false)
        parts = totalParts
        if needsGPU, !BGTaskScheduler.supportedResources.contains(.gpu) { return false }
        // Registering an identifier the Info.plist doesn't allow crashes the app, so check first
        // (test copies such as the Swift Playgrounds one don't have the entry).
        let prefix = "\(Bundle.main.bundleIdentifier ?? "app").generation."
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        guard permitted.contains(prefix + "*") else { return false }
        let identifier = prefix + UUID().uuidString
        self.title = "Saving \u{201C}\(title)\u{201D}"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                // The job may have ended before the system got here: then there's nothing left to do.
                guard let task = task as? BGContinuedProcessingTask, let self, self.identifier == identifier else {
                    task.setTaskCompleted(success: true)
                    return
                }
                task.progress.totalUnitCount = Int64(max(self.partsBefore + self.parts, 1))
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in self?.expired(identifier) }
                }
                self.task = task
            }
        }
        guard registered else { return false }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: self.title, subtitle: "Starting")
        request.strategy = .fail
        if needsGPU { request.requiredResources = .gpu }
        do {
            self.identifier = identifier
            self.wantsGPU = needsGPU
            self.onExpire = onExpire
            try BGTaskScheduler.shared.submit(request)
            return true
        } catch {
            finish(success: false)
            return false
        }
    }

    func update(done: Int, total: Int) {
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask else { return }
        task.progress.totalUnitCount = Int64(max(partsBefore + total, 1))
        task.progress.completedUnitCount = Int64(partsBefore + done)
        task.updateTitle(title, subtitle: "Part \(min(done + 1, total)) of \(total)")
    }

    /// Every task must be reported as completed, or the system may end the app.
    func finish(success: Bool) {
        if #available(iOS 26, *) {
            if let task = task as? BGContinuedProcessingTask {
                task.setTaskCompleted(success: success)
            } else if let identifier {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) // it never started
            }
        }
        task = nil
        identifier = nil
        wantsGPU = false
        onExpire = nil
        partsBefore = 0
        parts = 0
    }

    /// The person stopped it from the Live Activity, or the system needed the resources back.
    private func expired(_ expiredIdentifier: String) {
        guard identifier == expiredIdentifier else { return }
        let handler = onExpire
        onExpire = nil
        handler?() // stops the reading
        finish(success: false)
    }
}
