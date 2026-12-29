import AppKit
import BrisaCore
import Observation

struct Volume: Sendable {
    let total, free: Int64
    /// Extra space macOS says it can release on demand. The Finder adds it to the free space.
    var purgeable: Int64 = 0
    var used: Int64 { total - free }
    let readAt = Date()
}

struct Reading: Identifiable, Sendable {
    let id = Date()
    let ticks: Ticks?
    let ram: Int64?
    let total: Int64
    let pressure: String?
    var cpu: Double?
}

protocol SystemMetricsProviding: Sendable {
    func read() -> Reading
    func volume() -> Volume?
}

struct SystemProbe: SystemMetricsProviding {
    func read() -> Reading {
        let s = br_host()
        let total = Int64(ProcessInfo.processInfo.physicalMemory)
        let ticks = s.cpuOK == 1 ? Ticks(user: s.user, system: s.system, nice: s.nice, idle: s.idle) : nil
        let ram =
            s.memoryOK == 1
            ? Metrics.memory(
                anonymous: s.anonymous, purgeable: s.purgeable,
                wired: s.wired, compressed: s.compressed, page: s.page, total: total) : nil
        return Reading(ticks: ticks, ram: ram, total: total, pressure: Self.pressure(Int(s.pressure)))
    }
    static func pressure(_ value: Int) -> String? { [1: "Normal", 2: "Warning", 4: "Critical"][value] }

    func volume() -> Volume? {
        let url = FileManager.default.homeDirectoryForCurrentUser
        guard
            let values = try? url.resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
            ]),
            let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity,
            total > 0, (0...total).contains(free)
        else { return nil }
        let important = min(Int64(total), values.volumeAvailableCapacityForImportantUsage ?? 0)
        return Volume(total: Int64(total), free: Int64(free), purgeable: max(0, important - Int64(free)))
    }
}

struct ProcessRow: Identifiable, Sendable {
    struct Key: Hashable, Sendable {
        let pid: Int32
        let start: Int64
    }
    let id: Key
    let uid: UInt32
    let bytes: Int64
    let seconds: Double
    var name: String
    var group = "Background"
    var appID: String?
    var cpu: Double?
    var consecutive = 0
    /// Where the program is. Empty when macOS does not say.
    var path = ""
    var stop = StopKind.protected("")
    /// The app this program works for, as with the helpers of a browser.
    var owner: String? { ProcessPolicy.owner(path) }
}

/// What happened after the person asked for something, in one sentence.
struct Notice: Equatable, Sendable {
    let text: String
    var good = true
}

protocol ProcessProviding: Sendable {
    func read() -> ([ProcessRow], Int)
}

struct ProcessProbe: ProcessProviding {
    func read() -> ([ProcessRow], Int) {
        let count = br_pids(nil, 0)
        guard count > 0 else { return ([], 0) }
        let capacity = count + 256
        var ids = [Int32](repeating: 0, count: Int(capacity))
        let actual = br_pids(&ids, capacity)
        guard actual > 0 else { return ([], 0) }
        var rows = [ProcessRow]()
        var path = [CChar](repeating: 0, count: 4096)
        for pid in ids.prefix(Int(actual)) where pid > 0 {
            var sample = ProcessSample()
            var name = [CChar](repeating: 0, count: 256)
            guard br_process(pid, &sample, &name, 256) != 0 else { continue }
            var row = ProcessRow(
                id: .init(pid: pid, start: sample.start), uid: sample.uid, bytes: sample.resident,
                seconds: sample.seconds, name: Self.text(name))
            if br_process_path(pid, &path, Int32(path.count)) != 0 { row.path = Self.text(path) }
            rows.append(row)
        }
        return (rows, max(0, Int(actual) - rows.count))
    }
    private static func text(_ characters: [CChar]) -> String {
        String(decoding: characters.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

@MainActor @Observable
final class Monitor {
    private let system: any SystemMetricsProviding
    private let processes: any ProcessProviding
    private var source: (any DispatchSourceMemoryPressure)?
    private var eventPressure: String?
    private var previousTime: TimeInterval?
    private var sampling = false
    private var collectingProcesses = false
    private var hasBaseline = false
    private var generation = 0
    private var pollers = 0
    /// Something on screen shows the readings. The engine of the app says so.
    var visible = true
    var reading: Reading?
    var history: [Reading] = []
    var pressure: String? { reading?.pressure ?? eventPressure }
    var disk: Volume?
    var diskAttempted = false
    var rows: [ProcessRow] = []
    var unavailable = 0
    var processesAt: Date?
    var message: Notice?
    /// Programs asked to end that did not answer yet, and the ones that did not end in time.
    private(set) var ending = Set<ProcessRow.Key>()
    private(set) var stubborn = Set<ProcessRow.Key>()

    init(system: any SystemMetricsProviding = SystemProbe(), processes: any ProcessProviding = ProcessProbe()) {
        self.system = system
        self.processes = processes
    }

    func run(every seconds: Double = 3) async {
        let events = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        events.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                if let value = self?.source?.data.rawValue {
                    self?.eventPressure = SystemProbe.pressure(Int(value))
                }
            }
        }
        source?.cancel()
        source = events
        events.resume()
        hasBaseline = false
        var tick = 0
        while !Task.isCancelled {
            await update(volume: tick % 10 == 0)
            tick += 1
            try? await Task.sleep(for: .seconds(seconds))
        }
        events.cancel()
        if source === events {
            source = nil
            eventPressure = nil
        }
    }

    func update(volume: Bool = true) async {
        guard !sampling else { return }
        sampling = true
        defer { sampling = false }
        let probe = system
        let pair = await Task.detached(priority: .utility) {
            (probe.read(), volume ? probe.volume() : nil)
        }.value
        if volume { store(pair.1) }
        // A manual update right after a sample would measure almost nothing and erase the chart. The same happens
        // when the system repeats the previous counters. The next sample then covers the whole interval.
        if hasBaseline, let last = reading,
            pair.0.id.timeIntervalSince(last.id) < 1 || (last.ticks != nil && pair.0.ticks == last.ticks)
        {
            return
        }
        var next = pair.0
        next.cpu = next.ticks?.percent(since: hasBaseline ? reading?.ticks : nil)
        hasBaseline = true
        reading = next
        history.removeAll { next.id.timeIntervalSince($0.id) > 300 }
        if next.cpu == nil { history.removeAll() } else { history.append(next) }
    }

    private func store(_ volume: Volume?) {
        disk = volume
        diskAttempted = true
    }

    func refreshVolume() async {
        let probe = system
        store(await Task.detached(priority: .utility) { probe.volume() }.value)
    }

    /// The window and the panel of the menu bar may ask at the same time. They share the same readings.
    func pollProcesses(active: Bool) async {
        guard active else { return }
        if pollers == 0 {
            generation += 1
            previousTime = nil
        }
        pollers += 1
        defer { pollers -= 1 }
        if pollers > 1 && processesAt.map({ Date().timeIntervalSince($0) < 5 }) == true {
            try? await Task.sleep(for: .seconds(4))
        }
        var first = pollers == 1
        while !Task.isCancelled {
            await refreshProcesses()
            // CPU needs two readings. The second comes sooner so that the column does not stay empty.
            try? await Task.sleep(for: .seconds(first ? 1 : 5))
            first = false
        }
    }

    /// Apps with a place in the Dock, and menu bar apps that did not come with macOS, answer a normal request to quit.
    private func decide(_ row: ProcessRow, _ app: NSRunningApplication?) -> StopKind {
        let regular = app?.activationPolicy == .regular
        let extra = app?.activationPolicy == .accessory && !row.path.hasPrefix("/System/")
        return ProcessPolicy.decide(
            name: row.name, path: row.path, uid: row.uid, me: getuid(), app: regular || extra,
            mine: row.id.pid == ProcessInfo.processInfo.processIdentifier)
    }

    func refreshProcesses() async {
        guard !collectingProcesses else { return }
        collectingProcesses = true
        defer { collectingProcesses = false }
        let token = generation
        let probe = processes
        let (raw, denied) = await Task.detached(priority: .utility) { probe.read() }.value
        guard token == generation else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let old = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let apps = Dictionary(
            NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { a, _ in a })
        rows = raw.map { sample in
            var row = sample
            if let last = old[row.id], let previousTime {
                row.cpu = Metrics.processCPU(
                    seconds: row.seconds, previous: last.seconds, elapsed: now - previousTime)
                if (row.cpu ?? 0) >= 70 || row.bytes >= Int64(ProcessInfo.processInfo.physicalMemory / 8) {
                    row.consecutive = last.consecutive + 1
                }
            }
            if row.uid != getuid() { row.group = "System" }
            if let app = apps[row.id.pid] {
                row.name = app.localizedName ?? row.name
                row.appID = app.bundleIdentifier
                if app.activationPolicy == .regular { row.group = "Apps" }
            }
            row.stop = decide(row, apps[row.id.pid])
            return row
        }
        let alive = Set(rows.map(\.id))
        stubborn.formIntersection(alive)
        previousTime = now
        processesAt = Date()
        unavailable = denied
    }

    func application(_ row: ProcessRow) -> NSRunningApplication? {
        var sample = ProcessSample()
        guard br_process(row.id.pid, &sample, nil, 0) != 0, sample.start == row.id.start,
            let app = NSRunningApplication(processIdentifier: row.id.pid), app.bundleIdentifier == row.appID
        else { return nil }
        return app
    }

    private func alive(_ row: ProcessRow) -> Bool {
        var sample = ProcessSample()
        return br_process(row.id.pid, &sample, nil, 0) != 0 && sample.start == row.id.start
    }

    /// Asks first. Only after a request without an answer does the interface offer to force it.
    func end(_ row: ProcessRow, force: Bool = false) async {
        guard !ending.contains(row.id) else { return }
        guard alive(row) else {
            say("\(row.name) is not running anymore.")
            return
        }
        let app = application(row)
        // Decided again now: the list may be some seconds old.
        let kind = decide(row, app)
        switch kind {
        case .protected(let reason):
            say("\(row.name) stays. " + reason, good: false)
            return
        case .quit:
            guard let app, force ? app.forceTerminate() : app.terminate() else {
                say("macOS did not pass the request to \(row.name).", good: false)
                return
            }
        case .stop:
            let code = br_process_stop(row.id.pid, row.id.start, force ? 1 : 0)
            guard code == 0 || code == ESRCH else {
                say("macOS did not allow it for \(row.name).", good: false)
                return
            }
        }
        ending.insert(row.id)
        let others = Set(rows.filter { $0.path == row.path }.map(\.id))
        for _ in 0..<16 where alive(row) { try? await Task.sleep(for: .milliseconds(250)) }
        ending.remove(row.id)
        let gone = !alive(row)
        if gone { stubborn.remove(row.id) } else { stubborn.insert(row.id) }
        await refreshProcesses()
        if !gone {
            say(
                kind == .quit ? "\(row.name) is still open. It may be asking you something." : "\(row.name) did not stop.",
                good: false)
        } else if !row.path.isEmpty, kind == .stop,
            rows.contains(where: { $0.path == row.path && !others.contains($0.id) })
        {
            say("\(row.name) stopped and came back. Another program keeps it running.", good: false)
        } else {
            say("\(row.name) " + (force || kind == .stop ? "stopped." : "quit."))
        }
    }

    private func say(_ text: String, good: Bool = true) {
        let new = Notice(text: text, good: good)
        message = new
        Task {
            try? await Task.sleep(for: .seconds(8))
            if message == new { message = nil }
        }
    }
}
