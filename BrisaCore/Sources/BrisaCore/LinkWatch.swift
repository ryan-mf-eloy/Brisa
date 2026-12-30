import Foundation

/// One connection between a program of this Mac and a server, as the kernel describes it. Reading it sends nothing.
public struct Wire: Sendable, Equatable {
    /// Where the kernel keeps the list. Its format is in the public headers of macOS.
    public static let list = "net.inet.tcp.pcblist64"
    public let id: String
    public let host: String
    /// Both sides already spoke.
    public let open: Bool
    /// How many times the last words were sent again without an answer.
    public let again: Int
    /// Seconds an answer usually takes on it. Zero while nobody answered.
    public let delay: TimeInterval
    /// Changes whenever something arrives.
    public let heard: UInt32
    public init(id: String, host: String, open: Bool, again: Int, delay: TimeInterval, heard: UInt32) {
        self.id = id
        self.host = host
        self.open = open
        self.again = again
        self.delay = delay
        self.heard = heard
    }
}

/// Learns from the connections the programs already have whether the internet answers. A Mac where no program wants the
/// internet learns nothing, and then there is nothing to tell either.
public struct WireWatch: Sendable {
    /// What one look showed.
    public struct Voices: Sendable, Equatable {
        /// Connections that received something since the last look.
        public var heard = 0
        /// Servers that do not answer.
        public var deaf = 0
        /// Since when no server answers although programs ask.
        public var silence: TimeInterval = 0
        /// How long an answer takes, in the middle of the connections in use.
        public var delay: TimeInterval?
        public init() {}
    }
    private var old: [String: Wire]?
    private var since: TimeInterval?

    public init() {}

    /// - Parameter awake: seconds since the Mac started, without the time it slept.
    public mutating func look(_ wires: [Wire], awake: TimeInterval) -> Voices {
        // A printer or a disk of the house says nothing about the internet.
        let outside = wires.filter { AddressScope($0.host) == .open }
        var result = Voices()
        if let old {
            let talking = outside.filter { wire in
                guard wire.open else { return false }
                guard let last = old[wire.id], last.open else { return true }
                return last.heard != wire.heard
            }
            result.heard = talking.count
            let delays = talking.map(\.delay).filter { $0 > 0 }.sorted()
            // One slow server is a slow server. Several are a slow connection.
            if delays.count >= 3 { result.delay = delays[delays.count / 2] }
        }
        result.deaf = Set(outside.filter { $0.again > 0 }.map(\.host)).count
        // Programs that gave up asking do not prove that somebody answered. Only an answer ends the silence.
        if result.heard > 0 {
            since = nil
        } else if result.deaf > 0, since == nil {
            since = awake
        }
        result.silence = since.map { max(0, awake - $0) } ?? 0
        old = Dictionary(outside.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return result
    }

    /// Somebody answered in another way, as the test page.
    public mutating func answered() { since = nil }

    /// After sleep every connection looks old, and that means nothing.
    public mutating func forget() {
        old = nil
        since = nil
    }
}

/// When a silence deserves the question to the test page, and when it was asked enough. An app that insists on a server
/// that is gone must not make Brisa ask Apple all night.
public struct Doubt: Sendable {
    private var asked: TimeInterval?
    /// How many times in a row the page answered, so that the silence was only of those servers.
    private var fine = 0
    public init() {}

    /// Two servers that do not answer are a stronger sign than one.
    static func patience(_ deaf: Int) -> TimeInterval { deaf >= 2 ? 15 : 45 }
    var pause: TimeInterval { [40, 300, 900][min(fine, 2)] }

    /// Something may be wrong, so the next look should come soon.
    public func grows(_ voices: WireWatch.Voices, awake: TimeInterval) -> Bool {
        voices.heard == 0 && voices.deaf > 0 && may(awake)
    }
    public func asks(_ voices: WireWatch.Voices, awake: TimeInterval) -> Bool {
        voices.silence >= Self.patience(voices.deaf) && may(awake)
    }
    private func may(_ awake: TimeInterval) -> Bool { asked.map { awake - $0 >= pause } ?? true }

    public mutating func heard(_ answer: LinkAnswer, awake: TimeInterval) {
        asked = awake
        fine = answer == .yes ? fine + 1 : 0
    }
    /// Without the page, only several silent servers for longer are a proof.
    public static func proves(_ voices: WireWatch.Voices) -> Bool { voices.silence >= 90 && voices.deaf >= 3 }
    /// Another network, another story.
    public mutating func forget() { self = Doubt() }
}

/// The small page Apple keeps for testing a network. macOS asks for it whenever it joins one.
public enum TestPage {
    public static let host = "captive.apple.com"
    public static let request = "GET /hotspot-detect.html HTTP/1.0\r\nHost: \(host)\r\nUser-Agent: Brisa\r\nConnection: close\r\n\r\n"
    /// Another page in its place is the sign-in of a hotel or an airport.
    public static func answer(_ text: String) -> LinkAnswer {
        guard text.hasPrefix("HTTP/") else { return .none }
        return text.contains(">Success<") ? .yes : .signIn
    }
}

public enum LinkAnswer: Sendable, Equatable {
    case yes, none, signIn, unknown
}
