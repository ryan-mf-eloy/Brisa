import AppKit
import BrisaCore
import CFNetwork
import Network
import SystemConfiguration
import os

/// Where the alerts read the Mac. Only `page` sends something, and only when the programs of the Mac already get no
/// answer from the internet.
struct AlertSource: Sendable {
    /// What is due this time. The rest is not read.
    struct Order: Sendable {
        var load = false, programs = false, space = false, network = false, wires = false
    }
    struct Answer: Sendable {
        var reading: Reading?
        var rows: [ProcessRow]?
        var volume: Volume?
        var network: NetworkSnapshot?
        /// Interfaces with a cable or a Wi-Fi network at the other end.
        var links = Set<String>()
        var wires: [Wire]?
        var proxied = false
    }
    var read: @Sendable (Order) -> Answer
    var page: @Sendable () async -> LinkAnswer
    var heat: @Sendable () -> HeatState

    static let mac = AlertSource(
        read: { order in
            var answer = Answer()
            if order.load { answer.reading = SystemProbe().read() }
            if order.programs { answer.rows = ProcessProbe().read().0 }
            if order.space { answer.volume = SystemProbe().volume() }
            if order.network {
                answer.network = NetworkProbe().read()
                answer.links = WireProbe.links()
            }
            if order.wires {
                answer.wires = WireProbe.read()
                answer.proxied = WireProbe.proxied()
            }
            return answer
        }, page: { await WireProbe.ask() },
        heat: { HeatState(rawValue: ProcessInfo.processInfo.thermalState.rawValue) ?? .nominal })
}

/// The connections of this Mac, as the kernel lists them to any program. No name of a program and no content is there.
enum WireProbe {
    static func read() -> [Wire] {
        let name = Wire.list
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        size += size / 4 + 4096
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return [] }
        return bytes.withUnsafeBytes { decode(UnsafeRawBufferPointer(rebasing: $0[..<size])) }
    }

    static func decode(_ raw: UnsafeRawBufferPointer) -> [Wire] {
        guard raw.count >= 4 else { return [] }
        var list = [Wire]()
        let least = MemoryLayout<xtcpcb64>.size
        var at = Int(raw.loadUnaligned(as: UInt32.self))
        while at > 0, at + least <= raw.count {
            let length = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
            // The list ends with a short entry.
            guard length >= least else { break }
            let item = raw.loadUnaligned(fromByteOffset: at, as: xtcpcb64.self)
            at += length
            let pcb = item.xt_inpcb
            var text = [CChar](repeating: 0, count: 64)
            if Int32(pcb.inp_vflag) & INP_IPV4 != 0 {
                var address = pcb.inp_dependfaddr.inp46_foreign.ia46_addr4
                inet_ntop(AF_INET, &address, &text, 64)
            } else {
                var address = pcb.inp_dependfaddr.inp6_foreign
                inet_ntop(AF_INET6, &address, &text, 64)
            }
            let host = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            // A program that only waits for others has nobody on the other side.
            guard pcb.inp_fport != 0 else { continue }
            list.append(
                Wire(
                    id: "\(pcb.inp_lport)-\(host)-\(pcb.inp_fport)", host: host, open: item.t_state == TCPS_ESTABLISHED,
                    // The kernel keeps the time of an answer in parts of 1/32 of a millisecond.
                    again: Int(item.t_rxtshift), delay: Double(item.t_srtt) / 32000, heard: item.t_rcvtime))
        }
        return list
    }

    static func links() -> Set<String> {
        guard let store = SCDynamicStoreCreate(nil, "Brisa" as CFString, nil, nil),
            let all = SCDynamicStoreCopyMultiple(
                store, nil, ["State:/Network/Interface/[^/]+/Link"] as CFArray) as? [String: [String: Any]]
        else { return [] }
        return Set(all.filter { $0.value["Active"] as? Bool == true }.compactMap { key, _ in
            key.split(separator: "/").dropLast().last.map(String.init)
        })
    }

    /// With a proxy, every program talks to the proxy, and the rest of the internet may be closed on purpose.
    static func proxied() -> Bool {
        proxied(CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:])
    }
    static func proxied(_ all: [String: Any]) -> Bool {
        var kinds = ["HTTPEnable", "HTTPSEnable", "SOCKSEnable", "ProxyAutoDiscoveryEnable"]
        // The file that Brisa writes to block sites sends everything else straight to the internet.
        if (all["ProxyAutoConfigURLString"] as? String).flatMap(BlockPlan.zones(ofAutomaticFile:)) == nil { kinds.append("ProxyAutoConfigEnable") }
        return kinds.contains { (all[$0] as? Int ?? 0) != 0 }
    }

    /// Asks for the page macOS itself uses to test a network. It carries nothing about the person or the Mac.
    static func ask(host: String = TestPage.host, port: UInt16 = 80, patience: TimeInterval = 8) async -> LinkAnswer {
        guard let port = NWEndpoint.Port(rawValue: port) else { return .unknown }
        let link = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let queue = DispatchQueue(label: "brisa.page", qos: .utility)
        let open = OSAllocatedUnfairLock(initialState: true)
        let page = OSAllocatedUnfairLock(initialState: Data())
        return await withCheckedContinuation { next in
            @Sendable func end(_ answer: LinkAnswer) {
                guard open.withLock({ was in defer { was = false }; return was }) else { return }
                link.cancel()
                next.resume(returning: answer)
            }
            // The answer may come in pieces, and more so on the bad line where it is asked.
            @Sendable func listen() {
                link.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, closed, problem in
                    let all = page.withLock { page in
                        page.append(data ?? Data())
                        return page
                    }
                    if problem != nil { return end(TestPage.broken(all)) }
                    if let answer = TestPage.answer(all, whole: closed) { return end(answer) }
                    listen()
                }
            }
            link.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    link.send(content: Data(TestPage.request.utf8), completion: .idempotent)
                    listen()
                case .failed: end(.none)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + patience) { end(TestPage.broken(page.withLock { $0 })) }
            link.start(queue: queue)
        }
    }
}

/// Looks at the Mac at a slow pace and passes what it sees to the rules. What changes seldom is read seldom, the list of
/// programs only when the processor is working, and what macOS tells by itself is heard instead of asked.
@MainActor final class AlertWatch {
    static let pace: TimeInterval = 15
    static let quick: TimeInterval = 5
    /// Between two readings of what changes slowly or costs more.
    static let seldom: TimeInterval = 55
    /// The same, for a disk with a lot of space.
    static let rarely: TimeInterval = 295

    var groups = Set<AlertGroup>()
    var muted = Set<String>() { didSet { rules.muted = hushed } }
    /// When Brisa itself works, it is because the person asked for it.
    private var hushed: Set<String> { muted.union(["program:Brisa"]) }
    var usesPage = true
    /// What the person blocked never answers, and that is no outage.
    var closed: () -> BlockList = { BlockList() }
    var report: ([AlertChange], Date) -> Void = { _, _ in }
    var memory: AlertMemory { rules.memory }
    private(set) var looks = 0

    private let source: AlertSource
    private let clock: () -> (Date, TimeInterval)
    private var rules = AlertRules()
    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var looking = false, hurry = false
    private var pressureEvents: (any DispatchSourceMemoryPressure)?
    private var path: NWPathMonitor?
    private var tokens = [any NSObjectProtocol]()

    private var last: (date: Date, awake: TimeInterval)?
    private var ticks: Ticks?
    private var working = false, pressed = false, roomy = false
    private var spaceAt = -TimeInterval.infinity, networkAt = -TimeInterval.infinity
    /// Time each program had used the processor, to know its average since then.
    private var used: (at: TimeInterval, seconds: [ProcessRow.Key: Double])?
    private var wires = WireWatch()
    private var doubt = Doubt()
    /// The next look comes sooner while something may be wrong with the connection.
    private var soon = false
    private var silentAt: TimeInterval?
    private var link = LinkLook()
    private var way = RouteState.unknown

    init(
        source: AlertSource = .mac,
        clock: @escaping () -> (Date, TimeInterval) = { (Date(), ProcessInfo.processInfo.systemUptime) }
    ) {
        self.source = source
        self.clock = clock
        rules.muted = hushed
    }
    var running: Bool { loop != nil }

    // MARK: Pace

    func start(memory: AlertMemory) {
        guard loop == nil else { return }
        rules = AlertRules(memory: memory)
        rules.muted = hushed
        listen()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                await self?.rest()
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        nap?.cancel()
        pressureEvents?.cancel()
        pressureEvents = nil
        path?.cancel()
        path = nil
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        ticks = nil
        used = nil
        wires.forget()
        way = .unknown
        link = LinkLook()
        spaceAt = -.infinity
        networkAt = -.infinity
    }

    /// macOS chooses the exact moment, together with the work of other programs, so that the Mac wakes up less.
    private func rest() async {
        let seconds = hurry ? 1 : soon ? Self.quick : Self.pace
        hurry = false
        let nap = Task { () -> Void in try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 3)) }
        self.nap = nap
        await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
    }
    /// Something happened. The next look comes now.
    private func nudge() {
        if looking { hurry = true } else { nap?.cancel() }
    }

    /// What macOS tells by itself costs nothing while nothing happens.
    private func listen() {
        let events = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        events.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.nudge() } }
        events.resume()
        pressureEvents = events
        tokens.append(
            NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.nudge() } })
        let path = NWPathMonitor()
        path.pathUpdateHandler = { [weak self] new in
            let state = Route(new).state
            Task { @MainActor in self?.follow(state) }
        }
        path.start(queue: DispatchQueue(label: "brisa.alerts", qos: .utility))
        self.path = path
    }
    func follow(_ state: RouteState) {
        way = state
        doubt.forget()
        networkAt = -.infinity
        nudge()
    }

    // MARK: One look

    func look() async {
        guard !looking else { return }
        looking = true
        defer { looking = false }
        let (date, awake) = clock()
        if let last, date.timeIntervalSince(last.date) - (awake - last.awake) > 30 { wake() }
        last = (date, awake)
        var order = AlertSource.Order()
        let performance = groups.contains(.performance)
        let connection = groups.contains(.connection)
        order.load = performance
        order.programs = performance && (working || pressed) && awake - (used?.at ?? -.infinity) >= Self.seldom
        order.space = groups.contains(.hardware) && awake - spaceAt >= (roomy ? Self.rarely : Self.seldom)
        let follows = AlertRules.troubled(link) || rules.waitsForTunnel
        order.network = connection && (follows || awake - networkAt >= Self.seldom)
        order.wires = connection
        let source = source
        let answer = await Task.detached(priority: .utility) { [order] in source.read(order) }.value
        guard !Task.isCancelled else { return }

        var look = MacLook(date: date, awake: awake)
        if performance {
            load(answer, &look)
            look.heat = source.heat()
        }
        if let volume = answer.volume {
            spaceAt = awake
            look.free = volume.free + volume.purgeable
            look.total = volume.total
            roomy = volume.free + volume.purgeable > AlertRules.Limit.low(volume.total) * 2
        }
        if connection { look.link = await self.connection(answer, awake) }
        guard !Task.isCancelled else { return }
        looks += 1
        let changes = rules.look(look)
        if !changes.isEmpty { report(changes, date) }
    }

    /// The Mac slept. What was read before says nothing about now.
    private func wake() {
        ticks = nil
        used = nil
        wires.forget()
        link.answer = .unknown
        networkAt = -.infinity
    }

    private func load(_ answer: AlertSource.Answer, _ look: inout MacLook) {
        guard let reading = answer.reading else { return }
        look.cpu = reading.ticks?.percent(since: ticks)
        ticks = reading.ticks ?? ticks
        look.pressure = ["Normal": .normal, "Warning": .warning, "Critical": .critical][reading.pressure ?? ""]
        if let rows = answer.rows { look.programs = programs(rows, &look) }
        let was = pressed
        pressed = look.pressure.map { $0 > .normal } ?? false
        // The worst news needs a name at once.
        if pressed && !was && look.programs == nil {
            used = nil
            hurry = true
        }
        guard let cpu = look.cpu else { return }
        let cores = cpu / 100 * Double(ProcessInfo.processInfo.activeProcessorCount)
        working = cpu >= AlertRules.Limit.idle || cores >= AlertRules.Limit.moved
        // With the whole processor this quiet, no program can be stuck, and nobody has to look for it.
        if !working && !pressed {
            look.programs = []
            used = nil
        }
    }

    private func programs(_ rows: [ProcessRow], _ look: inout MacLook) -> [Program]? {
        let seconds = Dictionary(rows.map { ($0.id, $0.seconds) }, uniquingKeysWith: { a, _ in a })
        let old = used
        used = (look.awake, seconds)
        let length = old.map { look.awake - $0.at } ?? 0
        // The first list has no average yet, but the size in memory is already there.
        guard old != nil || (look.pressure ?? .normal) > .normal else {
            return nil
        }
        look.programsFor = length
        let apps = Dictionary(
            NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let front = NSWorkspace.shared.frontmostApplication
        let me = ProcessInfo.processInfo.processIdentifier
        return rows.map { row in
            let app = apps[row.id.pid]
            let owner = row.owner
            let mine = row.id.pid == me
            let kind = ProcessPolicy.decide(
                name: row.name, path: row.path, uid: row.uid, me: getuid(), app: app?.activationPolicy == .regular, mine: mine)
            let page = row.path.contains("WebKit.framework")
            let before = old?.seconds[row.id] ?? (length > 0 ? 0 : row.seconds)
            return Program(
                id: "\(row.id.pid)-\(row.id.start)", name: mine ? "Brisa" : page ? "A web page" : Self.name(row, app, owner),
                cores: length > 0 ? max(0, row.seconds - before) / length : 0, bytes: row.bytes,
                front: front.map { $0.processIdentifier == row.id.pid || (owner != nil && $0.bundleURL?.path == owner) } ?? false,
                stoppable: kind.allowed || page)
        }
    }
    /// A helper takes the name of the app that opened it.
    private static func name(_ row: ProcessRow, _ app: NSRunningApplication?, _ owner: String?) -> String {
        if let owner {
            let file = (owner as NSString).lastPathComponent as NSString
            return file.deletingPathExtension
        }
        return app?.localizedName ?? row.name
    }

    // MARK: Connection

    private func connection(_ answer: AlertSource.Answer, _ awake: TimeInterval) async -> LinkLook {
        if let network = answer.network {
            networkAt = awake
            let real = network.connections.filter { $0.kind < .tunnel && answer.links.contains($0.id) }
            let first = real.first { $0.id == network.physical?.id } ?? real.min { $0.kind < $1.kind }
            link.linked = first != nil
            if let first {
                link.title = first.title
                link.addressed = first.usable
            }
            link.signal = first?.kind == .wifi ? network.radio?.signal : nil
            link.tunnels = Set(network.tunnels.filter { $0.name != nil || $0.whole }.map { $0.name ?? LinkLook.unnamed })
        }
        link.way = way
        guard let list = answer.wires, !answer.proxied, way == .available else {
            wires.forget()
            soon = false
            link.answer = .unknown
            link.delay = nil
            return link
        }
        let blocked = closed()
        let voices = wires.look(blocked.addresses.isEmpty ? list : list.filter { !blocked.closes($0.host) }, awake: awake)
        link.delay = voices.delay
        if voices.heard > 0 { link.answer = .yes } else { await decide(voices, awake) }
        // Until it is sure, and then until it is said.
        silentAt = link.answer == .none ? silentAt ?? awake : nil
        soon = silentAt.map { awake - $0 < 30 } ?? doubt.grows(voices, awake: awake)
        return link
    }

    /// The programs get no answer. It may be their server, so the test page of Apple decides.
    private func decide(_ voices: WireWatch.Voices, _ awake: TimeInterval) async {
        guard usesPage else {
            if Doubt.proves(voices) { link.answer = .none }
            return
        }
        guard doubt.asks(voices, awake: awake) else { return }
        let said = await source.page()
        doubt.heard(said, awake: awake)
        // An answer nobody understands changes nothing: neither a new problem nor the end of one.
        if said != .unknown { link.answer = said }
        if said == .yes { wires.answered() }
    }
}

#if DEBUG
    /// Invented hours of a bad day, for the interface tests, because no test machine is hot, full and offline on request.
    /// They go through the real rules, and what they write is marked as a test.
    enum AlertStory {
        static func tell(now: Date = Date()) -> [(AlertChange, Date)] {
            var rules = AlertRules()
            var result = [(AlertChange, Date)]()
            var date = now - 194 * 60
            var awake: TimeInterval = 9000
            func run(_ minutes: Double, _ set: (inout MacLook) -> Void) {
                for _ in 0..<Int(minutes * 2) {
                    date += 30
                    awake += 30
                    var look = MacLook(date: date, awake: awake)
                    look.programsFor = 30
                    look.link = net(.yes)
                    set(&look)
                    for change in rules.look(look) { result.append((change, date)) }
                }
            }
            func net(_ answer: LinkAnswer) -> LinkLook {
                var link = LinkLook()
                link.linked = true
                link.title = "Wi-Fi"
                link.way = .available
                link.answer = answer
                return link
            }
            let studio = Program(id: "1", name: "Blender", cores: 7.2, bytes: 6_400_000_000)
            let server = Program(id: "2", name: "node", cores: 0.99, bytes: 180_000_000)
            run(10) { $0.free = 60_000_000_000; $0.total = 494_000_000_000 }
            run(20) { $0.free = 17_600_000_000; $0.total = 494_000_000_000 }
            run(70) { _ in }
            run(8) { $0.link = net(.none) }
            run(40) { _ in }
            run(17) { $0.cpu = 14; $0.programs = [server] }
            run(20) { $0.cpu = 14; $0.programs = [server] }
            run(6) { $0.cpu = 97; $0.programs = [studio, server] }
            return result
        }
    }
#endif
