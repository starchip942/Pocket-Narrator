import Network
import Observation

/// Whether the connection is mobile data (or a phone's hotspot). With "Download on Wi-Fi only" on, iOS holds a download
/// back then without saying so, and the app has to.
@MainActor
@Observable
final class NetworkWatch {
    static let shared = NetworkWatch()

    private(set) var onMobileData = false
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let mobile = path.status == .satisfied && path.isExpensive
            Task { @MainActor in self?.onMobileData = mobile }
        }
        monitor.start(queue: .main)
    }
}
