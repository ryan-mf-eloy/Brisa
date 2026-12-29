import BrisaCore
import Foundation
import Network
import Observation

struct Route: Sendable {
    let state: RouteState
    let interface: String
    let costly, restricted, dns, ipv4, ipv6: Bool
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
            (.cellular, "Celular"), (.loopback, "Local"), (.other, "Outra"),
        ]
        let names = types.filter { path.usesInterfaceType($0.0) }.map(\.1)
        interface = names.isEmpty ? "Não indicada" : names.joined(separator: " · ")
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
        source.start(queue: DispatchQueue(label: "brisa.rede", qos: .utility))
    }
    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
