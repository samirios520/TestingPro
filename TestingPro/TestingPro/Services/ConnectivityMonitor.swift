import Network

/// Thin wrapper over NWPathMonitor. "Online" here only means "the OS has a route";
/// the sync engine still treats every request failure as a retryable failure.
final class ConnectivityMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "connectivity-monitor")

    func start(onChange: @escaping @MainActor (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in onChange(online) }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}
