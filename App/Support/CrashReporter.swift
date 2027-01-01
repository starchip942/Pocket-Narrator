import MetricKit
import Observation
import TTSCore

/// After a crash, iOS hands the app a description of it at the next launch (MetricKit). The app then asks once whether
/// to send it (the alert is in RootView). Apple gives developers no crash logs from App Store users through its API,
/// so without this the cause of a crash stays unknown.
///
/// Running out of memory isn't a crash to iOS, so those closings never show up here.
@MainActor @Observable
final class CrashReporter {
    /// There is a report the person hasn't answered about yet.
    private(set) var isAsking = false
    @ObservationIgnored private var receiver: Receiver?

    private static let reportKey = "crashReport"
    /// The person pressed Send, but it didn't get through (no connection). It goes out at a later launch.
    private static let agreedKey = "crashReportAgreed"

    init() {
        if StoreDemo.showsCrashReport {
            keep(FeedbackView.feedback(.test, "Simulator check"))
        } else if UserDefaults.standard.data(forKey: Self.reportKey) != nil {
            if UserDefaults.standard.bool(forKey: Self.agreedKey) { send() } else { isAsking = true }
        }
        let receiver = Receiver { [weak self] report in
            Task { @MainActor in self?.keep(report) }
        }
        self.receiver = receiver
        MXMetricManager.shared.add(receiver)
    }

    func send() {
        isAsking = false
        UserDefaults.standard.set(true, forKey: Self.agreedKey)
        guard let data = UserDefaults.standard.data(forKey: Self.reportKey),
              let report = try? JSONDecoder().decode(Feedback.self, from: data) else { return discard() }
        Task {
            // A newer crash may have taken its place meanwhile; that one needs its own answer.
            if await FeedbackView.post(report) == .sent, UserDefaults.standard.data(forKey: Self.reportKey) == data { discard() }
        }
    }

    func discard() {
        isAsking = false
        UserDefaults.standard.removeObject(forKey: Self.reportKey)
        UserDefaults.standard.removeObject(forKey: Self.agreedKey)
    }

    /// Keeps the newest crash only: asking about several at once would be a nuisance.
    private func keep(_ report: Feedback) {
        guard let data = try? JSONEncoder().encode(report) else { return }
        UserDefaults.standard.set(data, forKey: Self.reportKey)
        UserDefaults.standard.removeObject(forKey: Self.agreedKey)
        isAsking = true
    }
}

/// MetricKit calls this on a queue of its own.
private final class Receiver: NSObject, MXMetricManagerSubscriber, Sendable {
    private let found: @Sendable (Feedback) -> Void

    init(found: @escaping @Sendable (Feedback) -> Void) { self.found = found }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard let crash = payloads.sorted(by: { $0.timeStampEnd < $1.timeStampEnd }).last(where: { $0.crashDiagnostics?.isEmpty == false })?
            .crashDiagnostics?.last else { return }
        let text = CrashReport.text(reasons: [
            ("Exception type", crash.exceptionType?.stringValue),
            ("Exception code", crash.exceptionCode?.stringValue),
            ("Signal", crash.signal?.stringValue),
            ("Termination", crash.terminationReason),
            ("Objective-C exception", crash.exceptionReason?.exceptionName),
        ], callStackTree: crash.callStackTree.jsonRepresentation())
        // The versions of the moment it crashed, which an update may have changed since.
        found(Feedback(kind: .crash, message: text, app: "\(crash.applicationVersion) (\(crash.metaData.applicationBuildVersion))",
                       os: crash.metaData.osVersion, device: crash.metaData.deviceType))
    }
}
