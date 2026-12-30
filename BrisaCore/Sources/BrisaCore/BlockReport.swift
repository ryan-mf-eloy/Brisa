import Foundation

/// For how long something stays blocked.
public enum BlockSpan: CaseIterable, Sendable {
    case always, hour, hours, tomorrow
    public var title: String {
        switch self {
        case .always: "Until I unblock"
        case .hour: "For 1 hour"
        case .hours: "For 4 hours"
        case .tomorrow: "Until tomorrow"
        }
    }
    public func end(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .always: nil
        case .hour: now.addingTimeInterval(3600)
        case .hours: now.addingTimeInterval(4 * 3600)
        case .tomorrow: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        }
    }
}

/// One connection of this Mac with the outside, as the tool of macOS lists them. It needs no password.
public struct Flow: Hashable, Sendable {
    public let program, kind, port, address: String

    public static func read(_ text: String) -> [Flow] {
        var program = ""
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let middle = line.range(of: "<->") else {
                program = String(line.prefix { $0 != "," })
                return nil
            }
            let words = line[..<middle.lowerBound].split(separator: " ")
            let far = line[middle.upperBound...].prefix { $0 != "," }
            guard words.count == 2, let near = words[1].lastIndex(where: { $0 == ":" || $0 == "." }),
                let end = far.lastIndex(where: { $0 == ":" || $0 == "." })
            else { return nil }
            return Flow(
                program: program, kind: String(words[0].dropLast()), port: String(words[1][words[1].index(after: near)...]),
                address: String(far[..<end].prefix { $0 != "%" }))
        }
    }

    /// The newest protocol of the web, inside Safari itself. The firewall does not see these connections.
    public func isHidden(near: [String]) -> Bool {
        kind == "quic" && program.hasPrefix("com.apple.WebKi") && near.contains(where: address.hasPrefix)
    }
}

/// An app that opens sites.
public struct Browser: Codable, Hashable, Sendable {
    public let id, name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
    /// Made with the web view of macOS, as Safari. The others ask the automatic file before each request.
    public var isApple: Bool {
        ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser"].contains(id)
    }
}

/// What happened when the list was tried on this Mac.
public struct BlockFacts: Codable, Sendable, Equatable {
    /// The automatic file of the network in use.
    public enum Automatic: String, Codable, Sendable { case ours, other, missing }
    /// Entries that answered an ordinary request.
    public var reached: Set<String> = []
    /// Sites whose name leads nowhere.
    public var named: Set<String> = []
    /// Sites that Safari and the apps of macOS send nowhere, with everything below them.
    public var routed: Set<String> = []
    /// Sites in the automatic file that Chrome, Edge and Firefox ask.
    public var covered: Set<String> = []
    public var automatic = Automatic.ours
    /// The firewall took the addresses since the Mac started.
    public var loaded = true
    /// macOS has the item that puts the list back after a restart.
    public var kept = true
    /// Browsers that were open before the last change and may still have what they had.
    public var open: [Browser] = []
    /// The list was made by the first version.
    public var old = false
    public init() {}
}

/// The state of each entry and the one thing to do about it, if there is one.
public struct BlockReport: Sendable, Equatable {
    public enum State: Sendable, Equatable { case blocked, partly, open }
    public enum Action: Sendable, Equatable { case apply, reopen([Browser]), network, items }
    public struct Advice: Sendable, Equatable {
        public let title, text, button: String
        public let action: Action
    }
    public let states: [String: State]
    public let advice: Advice?
    /// Every entry is closed. What a browser had before is another matter.
    public var holds: Bool { states.values.allSatisfy { $0 == .blocked } }

    public init(_ list: BlockList, _ facts: BlockFacts) {
        var states = [String: State]()
        for site in list.sites {
            let whole = facts.named.contains(site) && facts.routed.contains(site) && !facts.reached.contains(site)
            states[site] = !whole ? .open : facts.automatic == .other ? .partly : .blocked
        }
        for address in list.addresses { states[address] = facts.loaded && !facts.reached.contains(address) ? .blocked : .open }
        self.states = states
        advice = list.isEmpty ? nil : Self.advice(list, facts, states)
    }

    private static func advice(_ list: BlockList, _ facts: BlockFacts, _ states: [String: State]) -> Advice? {
        if facts.old {
            return Advice(
                title: "This list can be stronger",
                text: "An earlier Brisa made it, and a browser that was already open could go around it.", button: "Strengthen",
                action: .apply)
        }
        let open = list.entries.filter { states[$0] == .open }
        if !open.isEmpty {
            let whole = open.allSatisfy { list.addresses.contains($0) ? facts.loaded : facts.named.contains($0) && facts.routed.contains($0) }
            return Advice(
                title: open.count == 1 ? "\(open[0]) is still open" : "\(open.count) entries are still open",
                text: whole
                    ? "Everything is in place, so something goes around it, as a VPN does."
                    : "A part of the block is missing. Another app or a tool may have changed it.",
                button: "Block again", action: .apply)
        }
        if facts.automatic == .other && !list.sites.isEmpty {
            return Advice(
                title: "Not blocked in every browser",
                text: "This network has a proxy of its own, and Chrome, Edge and Firefox send it every site. Safari is blocked.",
                button: "Network Settings", action: .network)
        }
        if !facts.open.isEmpty {
            let names = facts.open.map(\.name)
            let all = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
            let one = names.count == 1
            return Advice(
                title: "Reopen \(one ? names[0] : "\(names.count) browsers") to finish",
                text: "\(all) \(one ? "was" : "were") open before the block and may still have the site.",
                button: one ? "Reopen \(names[0])" : "Reopen", action: .reopen(facts.open))
        }
        if !facts.kept {
            return Advice(
                title: "It ends when the Mac restarts",
                text: "The item of Brisa that keeps the list is off. Block again, or turn it on in Login Items.", button: "Login Items",
                action: .items)
        }
        if facts.automatic == .missing && !list.sites.isEmpty {
            return Advice(
                title: "Only the usual names in some browsers",
                text: "Chrome, Edge and Firefox do not read the settings of Brisa now, as happens with a VPN. A rare address of the site may open.",
                button: "Network Settings", action: .network)
        }
        return nil
    }
}
