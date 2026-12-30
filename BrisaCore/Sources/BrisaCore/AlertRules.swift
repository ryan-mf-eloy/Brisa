import Foundation

/// A program at work, as an average since the look before.
public struct Program: Sendable, Equatable {
    /// Number and start, so that another program with the same number is another one.
    public let id: String
    /// The app it works for, or its own name.
    public let name: String
    /// 1 is one core of the processor, all the time.
    public let cores: Double
    public let bytes: Int64
    /// The person is looking at it.
    public let front: Bool
    /// Brisa may ask it to stop. The ones of macOS end by themselves.
    public let stoppable: Bool
    public init(id: String, name: String, cores: Double, bytes: Int64, front: Bool = false, stoppable: Bool = true) {
        self.id = id
        self.name = name
        self.cores = cores
        self.bytes = bytes
        self.front = front
        self.stoppable = stoppable
    }
}

public enum MemoryPressure: Int, Sendable, Comparable {
    case normal, warning, critical
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct LinkLook: Sendable, Equatable {
    /// The cable is in, or the Mac joined a Wi-Fi network.
    public var linked = false
    /// "Wi-Fi", as in System Settings.
    public var title = "The network"
    public var addressed = true
    public var way = RouteState.unknown
    public var answer = LinkAnswer.unknown
    /// Signal of the radio, in dBm, when the way out is Wi-Fi.
    public var signal: Int?
    /// Seconds an answer takes.
    public var delay: TimeInterval?
    /// VPNs with a name, or that carry everything. The other tunnels of macOS come and go.
    public var tunnels = Set<String>()
    /// One that carries everything and has no name in System Settings.
    public static let unnamed = "The VPN"
    public init() {}
}

/// Everything known at one moment. What was not read this time is nil, which is different from zero.
public struct MacLook: Sendable {
    public var date: Date
    /// Seconds since the Mac started, without the time it slept.
    public var awake: TimeInterval
    /// Busy share of the whole processor since the last look, from 0 to 100.
    public var cpu: Double?
    public var programs: [Program]?
    /// The time those averages cover.
    public var programsFor: TimeInterval = 0
    public var pressure: MemoryPressure?
    /// What the Finder calls available, and the size of the disk.
    public var free, total: Int64?
    public var heat: HeatState?
    public var link: LinkLook?
    public init(date: Date, awake: TimeInterval) {
        self.date = date
        self.awake = awake
    }
}

/// What was already said, by subject, so that closing the app does not make it say everything again.
public struct AlertMemory: Codable, Equatable, Sendable {
    struct Told: Codable, Equatable, Sendable {
        var date: Date
        var level: AlertLevel
        var open: Bool
    }
    var told = [String: Told]()
    public init() {}
    /// The longest rest is of days. What is older only takes space.
    mutating func trim(_ now: Date) {
        told = told.filter { $0.value.open || abs(now.timeIntervalSince($0.value.date)) < AlertLog.age }
    }
}

public struct AlertFact: Sendable, Equatable {
    public let key: String
    public let kind: AlertKind
    public let level: AlertLevel
    public let title, text: String
    public init(key: String, kind: AlertKind, level: AlertLevel, title: String, text: String) {
        self.key = key
        self.kind = kind
        self.level = level
        self.title = title
        self.text = text
    }
}

public enum AlertChange: Sendable, Equatable {
    case begins(AlertFact)
    /// It is over. Good news that the person waits for comes along.
    case ends(String, AlertFact?)
    /// It was going on when Brisa closed or the Mac slept, and nobody knows when it was over.
    case left(String)
}

/// When a reading deserves an alert. Each one has a limit to begin and another to end, a time it has to last, and a rest
/// before the same one may speak again. One episode speaks once, and once more only if it gets worse.
public struct AlertRules: Sendable {
    public enum Limit {
        /// Nothing is said right after the app opens or the Mac wakes up, when everything works at the same time.
        public static let opening: TimeInterval = 60
        public static let waking: TimeInterval = 90
        /// The whole processor, in percent, for minutes.
        public static let busy = 88.0, idle = 70.0
        public static let busyFor: TimeInterval = 5 * 60
        /// One program in one core, almost all the time. A call or a film uses less.
        public static let stuck = 0.9, moved = 0.7
        public static let stuckFor: TimeInterval = 15 * 60
        /// The person sees what is in front, so it may work three times longer.
        public static let front = 3.0
        public static let pressureFor: TimeInterval = 3 * 60
        public static let big = 500_000_000.0
        public static let hotFor: TimeInterval = 60
        public static let spaceFor: TimeInterval = 60
        /// Two levels of space: a share of a small disk, and a fixed size on a large one.
        public static func low(_ total: Int64) -> Int64 { min(total / 10, 20_000_000_000) }
        public static func scarce(_ total: Int64) -> Int64 { min(total / 33, 5_000_000_000) }
        public static let offlineFor: TimeInterval = 20
        public static let dropsFor: TimeInterval = 10 * 60
        public static let drops = 3
        /// Bars of the menu: at one of these the radio barely holds.
        public static let faint = -85, audible = -80
        public static let slow: TimeInterval = 1, quick: TimeInterval = 0.5
        public static let poorFor: TimeInterval = 3 * 60
        public static let tunnelFor: TimeInterval = 20
        /// The same strain of the Mac again, as on a day of heavy work.
        public static func strain(_ level: AlertLevel) -> TimeInterval { level == .urgent ? 2 * 3600 : 6 * 3600 }
    }

    private enum State { case bad(AlertLevel), between, good }
    private struct Episode {
        /// Seconds in a row, bad and good.
        var bad: TimeInterval = 0
        var good: TimeInterval = 0
        var began: Date?
        var at: TimeInterval?
        var told: AlertLevel?
    }

    public private(set) var memory: AlertMemory
    /// A VPN went away a moment ago. The next looks tell whether it comes back.
    public var waitsForTunnel: Bool { !missing.isEmpty }
    public var muted = Set<String>()
    private var episodes = [String: Episode]()
    /// Seconds each program has been stuck, by its number.
    private var runs = [String: TimeInterval]()
    private var last: (date: Date, awake: TimeInterval)?
    private var quiet: TimeInterval = 0
    private var wasOnline = false
    private var falls = [TimeInterval]()
    private var tunnels = [String: TimeInterval]()
    private var missing = [String: TimeInterval]()

    public init(memory: AlertMemory = AlertMemory()) {
        self.memory = memory
        if let told = memory.told["space"], told.open { episodes["space"] = Episode(told: told.level) }
    }

    public mutating func look(_ look: MacLook) -> [AlertChange] {
        var out = [AlertChange]()
        if let last {
            let slept = look.date.timeIntervalSince(last.date) - (look.awake - last.awake)
            if slept > 30 || look.awake < last.awake {
                quiet = look.awake + Limit.waking
                restart(&out)
            }
        } else {
            quiet = look.awake + Limit.opening
            restart(&out)
        }
        last = (look.date, look.awake)
        guard look.awake >= quiet else {
            settle(look)
            return out
        }
        processor(look, &out)
        programs(look, &out)
        pressure(look, &out)
        space(look, &out)
        heat(look, &out)
        if let link = look.link { connection(link, look, &out) }
        return out
    }

    /// The app was closed or the Mac slept. Only the disk stays as it was. The rest starts again, and good news about
    /// yesterday would help nobody.
    private mutating func restart(_ out: inout [AlertChange]) {
        for key in memory.told.filter({ $0.value.open && $0.key != "space" }).keys.sorted() {
            memory.told[key]?.open = false
            out.append(.left(key))
        }
        episodes = episodes.filter { $0.key == "space" && $0.value.told != nil }.mapValues { Episode(told: $0.told) }
        runs = [:]
        falls = []
        tunnels = [:]
        missing = [:]
    }
    private mutating func settle(_ look: MacLook) {
        if let link = look.link {
            wasOnline = Self.trouble(link) == nil && link.linked
            for name in link.tunnels where tunnels[name] == nil { tunnels[name] = look.awake }
        }
    }

    // MARK: The machine of an episode

    /// - Parameters:
    ///   - wait: how long it has to last before it is said, by level.
    ///   - calm: how long it has to be gone before it is over.
    ///   - rest: how long the same thing stays silent after it was said.
    ///   - whole: the reading is an average of the time since the last look, not the state of this instant.
    ///   - pace: how fast the time counts.
    private mutating func follow(
        _ key: String, _ state: State, _ look: MacLook, wait: (AlertLevel) -> TimeInterval, calm: TimeInterval,
        rest: (AlertLevel) -> TimeInterval, whole: Bool = false, pace: Double = 1, _ out: inout [AlertChange],
        over: (TimeInterval) -> AlertFact? = { _ in nil }, say: (AlertLevel) -> AlertFact?
    ) {
        var episode = episodes[key] ?? Episode()
        let seconds = episode.at.map { max(0, look.awake - $0) } ?? 0
        episode.at = look.awake
        defer { episodes[key] = episode }
        switch state {
        case .between:
            episode.good = 0
        case .good:
            episode.good += seconds
            if episode.told == nil {
                episode = Episode(at: look.awake)
            } else if episode.good >= calm {
                let length = episode.began.map { look.date.timeIntervalSince($0) } ?? 0
                finish(key, over(length), &out)
                episode = Episode(at: look.awake)
            }
        case .bad(let level):
            episode.good = 0
            if episode.began != nil || whole { episode.bad += seconds * pace }
            if episode.began == nil { episode.began = look.date.addingTimeInterval(whole ? -seconds : 0) }
            guard episode.bad >= wait(level), episode.told.map({ level > $0 }) ?? true, !muted.contains(key),
                rested(key, level, look.date, rest(level)), let fact = say(level)
            else { return }
            episode.told = level
            memory.told[key] = .init(date: look.date, level: level, open: true)
            out.append(.begins(fact))
        }
    }
    private func rested(_ key: String, _ level: AlertLevel, _ now: Date, _ rest: TimeInterval) -> Bool {
        guard let told = memory.told[key], !told.open || told.level >= level else { return true }
        let passed = now.timeIntervalSince(told.date)
        // A clock that went back says nothing.
        return level > told.level || passed >= rest || passed < -60
    }
    private mutating func finish(_ key: String, _ news: AlertFact?, _ out: inout [AlertChange]) {
        memory.told[key]?.open = false
        out.append(.ends(key, news))
    }

    // MARK: What each one means

    private mutating func processor(_ look: MacLook, _ out: inout [AlertChange]) {
        guard let cpu = look.cpu else { return }
        let top = look.programs.flatMap { Self.groups($0, by: \.cores).first }
        let front = top?.front == true
        let known = top.map { muted.contains("program:" + $0.name) } ?? false
        let state: State = cpu < Limit.idle ? .good : cpu < Limit.busy || known ? .between : .bad(.warning)
        follow(
            "processor", state, look, wait: { _ in Limit.busyFor }, calm: 60, rest: Limit.strain, whole: true,
            pace: front ? 1 / Limit.front : 1, &out
        ) { _ in
            // Without the list there is no name yet. The next look brings it.
            look.programs.flatMap(Self.behind).map {
                AlertFact(key: "processor", kind: .processor, level: .warning, title: "Your Mac is very busy", text: $0)
            }
        }
    }
    /// Who is behind a busy processor, in one sentence.
    static func behind(_ programs: [Program]) -> String? {
        let all = groups(programs, by: \.cores)
        let sum = all.reduce(0) { $0 + $1.value }
        guard let first = all.first, sum > 0 else { return nil }
        if first.value >= sum * 0.4 {
            return first.stoppable
                ? "\(first.name) is using most of the processor. Stop it if you do not need it."
                : "macOS is doing work of its own (\(first.name)). It usually ends by itself."
        }
        let names = all.prefix(2).map(\.name)
        return "Several programs are working at the same time. " + names.joined(separator: " and ") + " use the most."
    }

    private mutating func programs(_ look: MacLook, _ out: inout [AlertChange]) {
        guard let programs = look.programs else { return }
        var next = [String: TimeInterval]()
        var stuck = [String: Program]()
        for program in programs where program.stoppable {
            let before = runs[program.id]
            if program.cores >= Limit.stuck {
                next[program.id] = (before ?? 0) + look.programsFor / (program.front ? Limit.front : 1)
            } else if program.cores >= Limit.moved, let before {
                next[program.id] = before
            }
            if next[program.id] ?? 0 >= Limit.stuckFor { stuck[program.name] = stuck[program.name] ?? program }
        }
        runs = next
        let open = memory.told.filter { $0.key.hasPrefix("program:") && $0.value.open }.map(\.key)
        for key in open where !programs.contains(where: { "program:" + $0.name == key && next[$0.id] != nil }) {
            finish(key, nil, &out)
        }
        // While the whole Mac is busy, the other alert already names the program.
        guard episodes["processor"]?.told == nil else { return }
        for (name, program) in stuck.sorted(by: { $0.key < $1.key }) {
            let key = "program:" + name
            guard !muted.contains(key), memory.told[key]?.open != true, rested(key, .warning, look.date, 86400) else { continue }
            memory.told[key] = .init(date: look.date, level: .warning, open: true)
            let minutes = Words.time((runs[program.id] ?? 0) * (program.front ? Limit.front : 1))
            out.append(
                .begins(
                    AlertFact(
                        key: key, kind: .processor, level: .warning, title: "“\(name)” is working hard",
                        text: "It has kept the processor busy for \(minutes). Stop it if you do not need it.")))
        }
    }

    private mutating func pressure(_ look: MacLook, _ out: inout [AlertChange]) {
        guard let pressure = look.pressure else { return }
        let state: State = pressure == .critical ? .bad(.urgent) : pressure == .warning ? .bad(.warning) : .good
        follow(
            "memory", state, look, wait: { $0 == .urgent ? 0 : Limit.pressureFor }, calm: 60, rest: Limit.strain, &out
        ) { level in
            guard let programs = look.programs else { return nil }
            // Only a name that helps: an app the person can quit, and big enough to matter.
            let first = Self.groups(programs, by: { Double($0.bytes) }).first { $0.stoppable && $0.value >= Limit.big }
            let who = first.map { "\($0.name) uses the most, \(Words.size(Int64($0.value))). " } ?? ""
            return level == .urgent
                ? AlertFact(
                    key: "memory", kind: .memory, level: level, title: "The memory is almost full",
                    text: who + "Quit something now, or apps may stop answering.")
                : AlertFact(
                    key: "memory", kind: .memory, level: level, title: "The memory is running low",
                    text: who + "Quitting what you do not need makes the Mac faster.")
        }
    }

    private mutating func space(_ look: MacLook, _ out: inout [AlertChange]) {
        guard let free = look.free, let total = look.total, total > 0 else { return }
        let low = Limit.low(total)
        let state: State =
            free < Limit.scarce(total) ? .bad(.urgent) : free < low ? .bad(.warning) : free > low / 4 * 5 ? .good : .between
        follow("space", state, look, wait: { _ in Limit.spaceFor }, calm: 60, rest: { _ in 3 * 86400 }, &out) { level in
            level == .urgent
                ? AlertFact(
                    key: "space", kind: .space, level: level, title: "The disk is almost full",
                    text: "Only \(Words.size(free)) left. Apps may fail to save. Cleanup shows what can go.")
                : AlertFact(
                    key: "space", kind: .space, level: level, title: "The disk is getting full",
                    text: "\(Words.size(free)) free of \(Words.size(total)). Cleanup shows what can go.")
        }
    }

    private mutating func heat(_ look: MacLook, _ out: inout [AlertChange]) {
        guard let heat = look.heat else { return }
        let state: State = heat == .critical ? .bad(.urgent) : heat == .serious ? .bad(.warning) : .good
        follow("heat", state, look, wait: { $0 == .urgent ? 0 : Limit.hotFor }, calm: 120, rest: Limit.strain, &out) { level in
            level == .urgent
                ? AlertFact(
                    key: "heat", kind: .heat, level: level, title: "Your Mac is too hot",
                    text: "macOS is slowing it down. Let it rest somewhere cool, with the vents free.")
                : AlertFact(
                    key: "heat", kind: .heat, level: level, title: "Your Mac is hot",
                    text: "macOS may slow it down. Give it air, and see what is working hard.")
        }
    }

    // MARK: Connection

    /// Why a Mac that is linked to a network has no internet, in words. Nil when it has, or when nobody knows.
    static func trouble(_ link: LinkLook) -> (title: String, text: String)? {
        guard link.linked else { return nil }
        let signIn = ("The network asks for a sign-in", "Open the browser to finish, and the internet comes back.")
        switch (link.way, link.answer) {
        case (.requiresConnection, _), (_, .signIn): return signIn
        case (.offline, _):
            return (
                "No internet",
                link.addressed
                    ? "\(link.title) is connected, but it does not lead to the internet. Look at the router."
                    : "\(link.title) is connected, but the network gave no address to your Mac. Restart the router.")
        case (_, .none): return ("No internet", "\(link.title) is connected, but nobody answers outside. Look at the router.")
        default: return nil
        }
    }

    /// The connection has a problem that deserves a closer look.
    public static func troubled(_ link: LinkLook) -> Bool { trouble(link) != nil }

    private mutating func connection(_ link: LinkLook, _ look: MacLook, _ out: inout [AlertChange]) {
        let trouble = Self.trouble(link)
        let online = link.linked && trouble == nil && link.way != .unknown
        // Without the cable or the Wi-Fi network there is nothing to fall: the person turned it off or went away.
        if wasOnline && !online && link.linked && link.way != .unknown { falls.append(look.awake) }
        if link.way != .unknown { wasOnline = online }
        falls.removeAll { look.awake - $0 > Limit.dropsFor }

        // Turning the Wi-Fi off is a choice of the person. It ends the episode without good news.
        let linked = link.linked
        let state: State = trouble != nil ? .bad(.warning) : online || !linked ? .good : .between
        follow(
            "internet", state, look, wait: { _ in Limit.offlineFor }, calm: linked ? 5 : 0, rest: { _ in 600 }, &out,
            over: { length in
                guard linked else { return nil }
                return AlertFact(
                    key: "internet", kind: .connection, level: .info, title: "The internet is back",
                    text: "It was away for \(Words.time(length)).")
            }
        ) { _ in
            trouble.map { AlertFact(key: "internet", kind: .connection, level: .warning, title: $0.title, text: $0.text) }
        }

        let shaky: State = falls.count >= Limit.drops ? .bad(.warning) : falls.isEmpty && online ? .good : .between
        follow("drops", shaky, look, wait: { _ in 0 }, calm: 60, rest: { _ in 6 * 3600 }, &out) { [falls] _ in
            AlertFact(
                key: "drops", kind: .connection, level: .warning, title: "The connection keeps dropping",
                text: "It went away \(falls.count) times in 10 minutes. The router or the cable may need a look.")
        }

        guard online else {
            if episodes["quality"]?.told == nil { episodes["quality"] = nil }
            return tunnel(link, look, online, &out)
        }
        let faint = link.signal.map { $0 <= Limit.faint } ?? false
        let slow = link.delay.map { $0 >= Limit.slow } ?? false
        let fine = (link.signal ?? 0) >= Limit.audible && (link.delay ?? 0) <= Limit.quick
        follow(
            "quality", faint || slow ? .bad(.warning) : fine ? .good : .between, look, wait: { _ in Limit.poorFor },
            calm: 120, rest: { _ in 12 * 3600 }, &out
        ) { _ in
            faint
                ? AlertFact(
                    key: "quality", kind: .connection, level: .warning, title: "The Wi-Fi is very weak here",
                    text: "Come closer to the router, or pages and calls may stop.")
                : AlertFact(
                    key: "quality", kind: .connection, level: .warning, title: "The internet is very slow",
                    text: "Each answer takes \(Words.seconds(link.delay ?? 0)). A large download may be filling it.")
        }
        tunnel(link, look, online, &out)
    }

    /// Only a VPN that stayed for a while can be missed, and only while the rest of the connection works.
    private mutating func tunnel(_ link: LinkLook, _ look: MacLook, _ online: Bool, _ out: inout [AlertChange]) {
        for name in link.tunnels {
            missing[name] = nil
            tunnels[name] = tunnels[name] ?? look.awake
            if memory.told["vpn:" + name]?.open == true { finish("vpn:" + name, nil, &out) }
        }
        guard online else {
            missing = missing.mapValues { _ in look.awake }
            return
        }
        for (name, since) in tunnels where !link.tunnels.contains(name) {
            guard let gone = missing[name] else {
                missing[name] = look.awake
                continue
            }
            guard look.awake - gone >= Limit.tunnelFor else { continue }
            tunnels[name] = nil
            missing[name] = nil
            let key = "vpn:" + name
            guard gone - since >= 60, rested(key, .warning, look.date, 3600), !muted.contains(key) else { continue }
            memory.told[key] = .init(date: look.date, level: .warning, open: true)
            out.append(
                .begins(
                    AlertFact(
                        key: key, kind: .connection, level: .warning, title: name == LinkLook.unnamed ? "\(name) is off" : "“\(name)” is off",
                        text: "Your connection goes out without it now. If you did not turn it off, open it again.")))
        }
    }

    // MARK: Programs together

    struct Weight {
        let name: String
        let value: Double
        let front, stoppable: Bool
    }
    /// The helpers of an app count as the app, the heaviest first.
    static func groups(_ programs: [Program], by value: (Program) -> Double) -> [Weight] {
        Dictionary(grouping: programs, by: \.name).map { name, list in
            Weight(
                name: name, value: list.reduce(0) { $0 + value($1) }, front: list.contains(where: \.front),
                stoppable: list.contains(where: \.stoppable))
        }.sorted { ($1.value, $0.name) < ($0.value, $1.name) }
    }
}

/// Numbers inside a sentence, always in English, like the rest of the interface.
enum Words {
    static func time(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "less than a minute" }
        if minutes == 1 { return "1 minute" }
        if minutes < 90 { return "\(minutes) minutes" }
        let hours = Int((seconds / 3600).rounded())
        return hours == 1 ? "1 hour" : "\(hours) hours"
    }
    static func seconds(_ value: TimeInterval) -> String {
        let tenths = Int((value * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10) s" : "\(tenths / 10).\(tenths % 10) s"
    }
    /// In the units of the Finder.
    static func size(_ bytes: Int64) -> String {
        let units = ["TB", "GB", "MB"]
        var size = 1_000_000_000_000.0
        for unit in units {
            if Double(bytes) >= size || unit == "MB" {
                let value = Double(max(0, bytes)) / size
                let tenths = Int((value * 10).rounded())
                return value >= 10 || tenths % 10 == 0 ? "\(Int(value.rounded())) \(unit)" : "\(tenths / 10).\(tenths % 10) \(unit)"
            }
            size /= 1000
        }
        return ""
    }
}
