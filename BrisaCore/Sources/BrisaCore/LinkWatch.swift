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
        // An answer nobody understands is no reason to insist either.
        fine = answer == .yes || answer == .unknown ? fine + 1 : 0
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
    /// Enough for this page, and for the beginning of any other.
    public static let limit = 16_384

    /// What the text that arrived so far means, or nil while the rest may change it. Another complete page in its place,
    /// or the way to another one, is the sign-in of a hotel. An error of a server on the way is neither an outage nor a
    /// sign-in, and nobody should be told about it.
    /// - Parameter whole: nothing else comes.
    public static func answer(_ data: Data, whole: Bool) -> LinkAnswer? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return whole ? .unknown : nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, first[0].hasPrefix("HTTP/"), let code = Int(first[1]) else { return .unknown }
        if [301, 302, 303, 307, 308].contains(code) { return .signIn }
        guard code == 200 else { return .unknown }
        let body = data[end.upperBound...]
        if body.range(of: Data(">Success<".utf8)) != nil { return .yes }
        // Closing is the end only when no size was promised. A page that was cut in the middle says nothing.
        var complete = whole
        if let size = size(lines) { complete = body.count >= size }
        guard complete || data.count >= limit else { return whole ? .unknown : nil }
        return body.isEmpty ? .unknown : .signIn
    }

    private static func size(_ headers: [String]) -> Int? {
        let name = "content-length:"
        let line = headers.first { $0.lowercased().hasPrefix(name) }
        return line.flatMap { Int($0.dropFirst(name.count).trimmingCharacters(in: .whitespaces)) }
    }

    /// The patience ended, or the connection broke. Somebody who began to answer is there.
    public static func broken(_ data: Data) -> LinkAnswer {
        data.isEmpty ? .none : answer(data, whole: false) ?? .unknown
    }
}

public enum LinkAnswer: Sendable, Equatable {
    case yes, none, signIn, unknown
}
