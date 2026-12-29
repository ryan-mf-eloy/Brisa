import Foundation

/// One network interface with what macOS says about it now.
public struct Connection: Sendable, Equatable, Identifiable {
    public enum Kind: Int, Sendable, Comparable {
        case wifi, wired, cellular, tunnel, bridge, other
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    public let id: String
    public let title: String
    public let kind: Kind
    public let ipv4, ipv6: [String]
    public let hardware: String?
    public let active: Bool
    /// Bytes since the Mac started, or since the interface appeared.
    public let received, sent: UInt64

    public init(
        id: String, title: String, kind: Kind, ipv4: [String], ipv6: [String], hardware: String? = nil,
        active: Bool, received: UInt64 = 0, sent: UInt64 = 0
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.ipv4 = ipv4
        self.ipv6 = ipv6
        self.hardware = hardware
        self.active = active
        self.received = received
        self.sent = sent
    }
    /// Has an address that reaches something. The automatic `fe80` ones only reach the next device.
    public var usable: Bool {
        active && !(ipv4.filter { AddressScope($0) != .link } + ipv6.filter { AddressScope($0) != .link }).isEmpty
    }

    static let tunnels = ["utun", "ppp", "ipsec", "tun", "tap", "wg", "gpd", "feth"]
    public static func isTunnel(_ name: String) -> Bool {
        tunnels.contains { name.hasPrefix($0) && name.dropFirst($0.count).allSatisfy(\.isNumber) }
    }
}

public enum AddressScope: Sendable {
    case local, shared, link, loopback, open

    public init(_ address: String) {
        let text = address.lowercased()
        if text.contains(":") {
            if text == "::1" {
                self = .loopback
            } else if let first = UInt16(text.prefix { $0 != ":" }, radix: 16) {
                self = first & 0xffc0 == 0xfe80 ? .link : first & 0xfe00 == 0xfc00 ? .local : .open
            } else {
                self = .open
            }
            return
        }
        let parts = text.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else {
            self = .open
            return
        }
        switch (parts[0], parts[1]) {
        case (127, _): self = .loopback
        case (169, 254): self = .link
        case (10, _), (192, 168), (172, 16...31): self = .local
        case (100, 64...127): self = .shared
        default: self = .open
        }
    }
}

/// A VPN as it shows in the network of the Mac: a tunnel with an address of its own. macOS keeps other tunnels open for
/// its own services, without such an address, and those are not a VPN.
public struct Tunnel: Sendable, Equatable {
    public let link: Connection
    public let name: String?
    /// The way out of the Mac goes through it. Otherwise only some addresses do.
    public let whole: Bool

    /// - Parameters:
    ///   - outgoing: local addresses the Mac would use now to reach the internet.
    ///   - names: names given to the connections in System Settings, by interface.
    public static func find(_ links: [Connection], outgoing: [String], names: [String: String] = [:]) -> [Tunnel] {
        links.filter { $0.kind == .tunnel && $0.usable }.map { link in
            Tunnel(
                link: link, name: names[link.id] ?? known(link),
                whole: outgoing.contains { link.ipv4.contains($0) || link.ipv6.contains($0) })
        }.sorted { ($0.whole ? 0 : 1, $0.link.id) < ($1.whole ? 0 : 1, $1.link.id) }
    }

    /// Tailscale documents the block of addresses it gives to every device.
    static func known(_ link: Connection) -> String? {
        link.ipv6.contains { $0.lowercased().hasPrefix("fd7a:115c:a1e0:") } ? "Tailscale" : nil
    }
}

public struct Traffic: Sendable, Equatable, Identifiable {
    public let id: Date
    /// Bytes per second.
    public let down, up: Double

    /// Nil when the counters started again, as after the interface was turned off.
    public init?(from old: (Connection, Date), to new: (Connection, Date)) {
        let elapsed = new.1.timeIntervalSince(old.1)
        guard elapsed > 0.2, old.0.id == new.0.id, new.0.received >= old.0.received, new.0.sent >= old.0.sent else {
            return nil
        }
        id = new.1
        down = Double(new.0.received - old.0.received) / elapsed
        up = Double(new.0.sent - old.0.sent) / elapsed
    }
}

/// Address seen from outside, in the answer of the service the person chose to ask.
public struct PublicAddress: Sendable, Equatable {
    public static let service = URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!
    public let address: String
    /// Two letters, as in "BR".
    public let country: String?
    public init?(_ answer: String) {
        var values = [Substring: Substring]()
        for line in answer.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { values[pair[0]] = pair[1] }
        }
        guard let address = values["ip"], (3...45).contains(address.count),
            address.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" })
        else { return nil }
        self.address = String(address)
        country = values["loc"].flatMap { $0.count == 2 && $0 != "XX" ? String($0) : nil }
    }
}
