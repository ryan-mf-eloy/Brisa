import BrisaCore
import Foundation
import Network
import Observation

struct Route: Sendable {
    let state: RouteState
    let interface: String
    let costly, restricted, dns, ipv4, ipv6: Bool
    /// Symbol of the link that carries the route.
    let symbol: String
    let time = Date()
    init(_ path: NWPath) {
        switch path.status {
        case .satisfied: state = .available
        case .unsatisfied: state = .offline
        case .requiresConnection: state = .requiresConnection
        @unknown default: state = .unknown
        }
        let types: [(NWInterface.InterfaceType, String)] = [
            (.wifi, "Wi-Fi"), (.wiredEthernet, "Ethernet"),
            (.cellular, "Cellular"), (.loopback, "Local"), (.other, "Other"),
        ]
        let names = types.filter { path.usesInterfaceType($0.0) }.map(\.1)
        interface = names.isEmpty ? "Unknown" : names.joined(separator: " · ")
        symbol =
            path.usesInterfaceType(.wifi)
            ? "wifi" : path.usesInterfaceType(.wiredEthernet)
                ? "cable.connector" : path.usesInterfaceType(.cellular) ? "antenna.radiowaves.left.and.right" : "network"
        costly = path.isExpensive
        restricted = path.isConstrained
        ipv4 = path.supportsIPv4
        ipv6 = path.supportsIPv6
        dns = path.supportsDNS
    }
}

@MainActor protocol NetworkMonitoring {
    func start()
    func stop()
}

@MainActor @Observable final class NetworkMonitor: NetworkMonitoring {
    var route: Route?
    private var monitor: NWPathMonitor?
    func start() {
        guard monitor == nil else { return }
        route = nil
        let source = NWPathMonitor()
        monitor = source
        source.pathUpdateHandler = { [weak self] path in
            let result = Route(path)
            Task { @MainActor in self?.route = result }
        }
        source.start(queue: DispatchQueue(label: "brisa.network", qos: .utility))
    }
    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
