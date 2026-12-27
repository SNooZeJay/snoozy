import Foundation
import Network

/// Single source of truth for "can this phone reach the network right now".
/// Streaming surfaces use it to explain a failure instead of showing an empty
/// list, which reads as "nothing found" when the truth is "nothing was asked".
public final class NetworkStatus: ObservableObject, @unchecked Sendable {
    public static let shared = NetworkStatus()

    @Published public private(set) var isOnline: Bool = true
    @Published public private(set) var isExpensive: Bool = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.snoozy.network-status")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isOnline != online { self.isOnline = online }
                if self.isExpensive != expensive { self.isExpensive = expensive }
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
