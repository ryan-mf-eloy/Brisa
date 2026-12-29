import BrisaCore
import CoreWLAN
import Foundation
import Network
import Observation
import SystemConfiguration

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

/// The radio link. macOS only tells the name of the network to apps with access to the location, so it is not here.
struct Radio: Sendable, Equatable {
    /// In dBm, always negative: nearer to zero is stronger.
    let signal: Int
    let megabits: Double
    let standard, band: String?
    let channel: Int?
    /// From 0 to 4, as in the bars of the menu.
    var bars: Int { signal >= -55 ? 4 : signal >= -65 ? 3 : signal >= -75 ? 2 : signal >= -85 ? 1 : 0 }
    var quality: String { ["Very weak", "Weak", "Fair", "Good", "Excellent"][bars] }
}

struct NetworkSnapshot: Sendable {
    var connections = [Connection]()
    var primary: Connection?
    var router: String?
    var dns = [String]()
    var tunnels = [Tunnel]()
    var radio: Radio?
    /// Addresses the Mac uses now to go out.
    var outgoing = [String]()
    let time = Date()
    /// The cable or the radio under everything. With a VPN on, macOS may give the tunnel as the main interface.
    var physical: Connection? {
        guard primary == nil || primary?.kind == .tunnel else { return primary }
        return connections.filter { $0.usable && $0.kind < .tunnel }.min { $0.kind < $1.kind } ?? primary
    }
}

extension Connection.Kind {
    var symbol: String {
        switch self {
        case .wifi: "wifi"
        case .wired: "cable.connector"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .tunnel: "lock.shield.fill"
        case .bridge, .other: "network"
        }
    }
}

protocol NetworkProviding: Sendable {
    func read() -> NetworkSnapshot
}

/// Reads what macOS already knows. Nothing here sends a packet.
struct NetworkProbe: NetworkProviding {
    func read() -> NetworkSnapshot {
        var result = NetworkSnapshot()
        let store = SCDynamicStoreCreate(nil, "Brisa" as CFString, nil, nil)
        func value(_ key: String) -> [String: Any] {
            store.flatMap { SCDynamicStoreCopyValue($0, key as CFString) } as? [String: Any] ?? [:]
        }
        let titles = Self.titles()
        let addresses = Self.addresses()
        result.connections = Self.samples().map { sample in
            let id = Self.text(sample.name)
            let hardware = Self.text(sample.hardware)
            return Connection(
                id: id, title: titles[id]?.0 ?? (Connection.isTunnel(id) ? "Tunnel" : id),
                kind: titles[id]?.1 ?? Self.kind(id),
                ipv4: addresses.filter { $0.0 == id && !$0.1.contains(":") }.map(\.1),
                ipv6: addresses.filter { $0.0 == id && $0.1.contains(":") }.map(\.1),
                hardware: hardware.isEmpty ? nil : hardware, active: sample.active != 0,
                received: sample.received, sent: sample.sent)
        }
        let global = value("State:/Network/Global/IPv4")
        let modern = value("State:/Network/Global/IPv6")
        let main = global["PrimaryInterface"] as? String ?? modern["PrimaryInterface"] as? String
        result.primary = result.connections.first { $0.id == main }
        result.router = global["Router"] as? String ?? modern["Router"] as? String
        result.dns = value("State:/Network/Global/DNS")["ServerAddresses"] as? [String] ?? []
        result.outgoing = [Self.outgoing(ipv6: false), Self.outgoing(ipv6: true)].compactMap { $0 }
        result.tunnels = Tunnel.find(result.connections, outgoing: result.outgoing, names: Self.names(store, value))
        if result.connections.contains(where: { $0.kind == .wifi && $0.active }) { result.radio = Self.radio() }
        return result
    }

    private static func samples() -> [ConnectionSample] {
        var list = [ConnectionSample](repeating: ConnectionSample(), count: 64)
        // Counted first: in one expression, Swift would read the list before the function fills it.
        let count = Int(br_connections(&list, 64))
        return Array(list.prefix(count))
    }

    /// Bytes received and sent by each interface since the Mac started. Light enough for several times a second.
    static func counters() -> [String: (received: UInt64, sent: UInt64)] {
        Dictionary(samples().map { (text($0.name), ($0.received, $0.sent)) }, uniquingKeysWith: { a, _ in a })
    }

    private static func addresses() -> [(String, String)] {
        var list = [AddressSample](repeating: AddressSample(), count: 256)
        let count = Int(br_addresses(&list, 256))
        return list.prefix(count).map { (text($0.name), text($0.text)) }
    }

    private static func outgoing(ipv6: Bool) -> String? {
        var buffer = [CChar](repeating: 0, count: 64)
        guard br_outgoing(ipv6 ? 1 : 0, &buffer, 64) != 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// C arrays arrive as tuples.
    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Names and kinds as in System Settings.
    private static func titles() -> [String: (String, Connection.Kind)] {
        var result = [String: (String, Connection.Kind)]()
        let kinds: [String: Connection.Kind] = [
            kSCNetworkInterfaceTypeIEEE80211 as String: .wifi, kSCNetworkInterfaceTypeEthernet as String: .wired,
            kSCNetworkInterfaceTypeWWAN as String: .cellular, kSCNetworkInterfaceTypePPP as String: .tunnel,
            kSCNetworkInterfaceTypeIPSec as String: .tunnel,
        ]
        for item in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
            guard let id = SCNetworkInterfaceGetBSDName(item) as String? else { continue }
            let title = SCNetworkInterfaceGetLocalizedDisplayName(item) as String? ?? id
            let type = SCNetworkInterfaceGetInterfaceType(item) as String? ?? ""
            result[id] = (title, kinds[type] ?? kind(id))
        }
        return result
    }

    private static func kind(_ id: String) -> Connection.Kind {
        if Connection.isTunnel(id) { return .tunnel }
        return id.hasPrefix("bridge") || id.hasPrefix("vmenet") ? .bridge : .other
    }

    /// The name the person gave to each VPN, when it is one of System Settings.
    private static func names(_ store: SCDynamicStore?, _ value: (String) -> [String: Any]) -> [String: String] {
        guard let store else { return [:] }
        var result = [String: String]()
        for family in ["IPv4", "IPv6"] {
            let pattern = "State:/Network/Service/[^/]+/" + family
            for key in SCDynamicStoreCopyKeyList(store, pattern as CFString) as? [String] ?? [] {
                guard let interface = value(key)["InterfaceName"] as? String, Connection.isTunnel(interface) else {
                    continue
                }
                let service = key.split(separator: "/").dropLast().last.map(String.init) ?? ""
                if let name = value("Setup:/Network/Service/" + service)["UserDefinedName"] as? String, !name.isEmpty {
                    result[interface] = name
                }
            }
        }
        return result
    }

    private static func radio() -> Radio? {
        guard let link = CWWiFiClient.shared().interface(), link.powerOn(), link.rssiValue() < 0 else { return nil }
        let channel = link.wlanChannel()
        let standards = [1: "Wi-Fi 2", 2: "Wi-Fi 1", 3: "Wi-Fi 3", 4: "Wi-Fi 4", 5: "Wi-Fi 5", 6: "Wi-Fi 6", 7: "Wi-Fi 7"]
        let bands = [1: "2.4 GHz", 2: "5 GHz", 3: "6 GHz"]
        return Radio(
            signal: link.rssiValue(), megabits: link.transmitRate(),
            standard: standards[Int(link.activePHYMode().rawValue)],
            band: channel.flatMap { bands[Int($0.channelBand.rawValue)] }, channel: channel?.channelNumber)
    }
}

@MainActor @Observable final class NetworkMonitor {
    enum Outside: Equatable {
        case unknown, asking, failed
        case known(PublicAddress)
    }
    static let window: TimeInterval = 120
    private let probe: any NetworkProviding
    var route: Route?
    private(set) var snapshot: NetworkSnapshot?
    /// Speed of the connection that carries the route, in the last two minutes.
    private(set) var traffic = [Traffic]()
    private(set) var outside = Outside.unknown
    private var monitor: NWPathMonitor?
    private var watchers = 0
    private var reading = false

    init(probe: any NetworkProviding = NetworkProbe()) { self.probe = probe }

    /// Runs while something on screen needs it. The window and the panel of the menu bar share the same readings.
    func watch() async {
        watchers += 1
        if watchers == 1 { start() }
        defer {
            watchers -= 1
            if watchers == 0 { stop() }
        }
        while !Task.isCancelled {
            await update()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func update() async {
        guard !reading, snapshot.map({ Date().timeIntervalSince($0.time) > 1 }) ?? true else { return }
        reading = true
        defer { reading = false }
        let probe = probe
        let new = await Task.detached(priority: .utility) { probe.read() }.value
        let old = snapshot
        snapshot = new
        // Another way out means another public address.
        if old?.outgoing != new.outgoing { outside = .unknown }
        guard let link = new.physical, let last = old?.physical, let old,
            let value = Traffic(from: (last, old.time), to: (link, new.time)), new.time.timeIntervalSince(old.time) < 12
        else {
            traffic = []
            return
        }
        traffic.append(value)
        traffic.removeAll { new.time.timeIntervalSince($0.id) > Self.window }
    }

    /// The only request Brisa makes, and only when the person asks for it.
    func askOutside() async {
        guard outside != .asking else { return }
        outside = .asking
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: PublicAddress.service, timeoutInterval: 10)
        request.setValue("Brisa", forHTTPHeaderField: "User-Agent")
        let answer = try? await session.data(for: request)
        let text = answer.map { String(decoding: $0.0.prefix(4096), as: UTF8.self) } ?? ""
        outside = PublicAddress(text).map(Outside.known) ?? .failed
    }

    func restart() {
        stop()
        start()
    }

    private func start() {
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
    private func stop() {
        monitor?.cancel()
        monitor = nil
        traffic = []
    }
}
