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
    static func pressure(_ value: Int) -> String? { [1: "Normal", 2: "Atenção", 4: "Crítica"][value] }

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
    var group = "Segundo plano"
    var appID: String?
    var cpu: Double?
    var consecutive = 0
    var mayQuit = false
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
        for pid in ids.prefix(Int(actual)) where pid > 0 {
            var sample = ProcessSample()
            var name = [CChar](repeating: 0, count: 256)
            guard br_process(pid, &sample, &name, 256) != 0 else { continue }
            rows.append(
                ProcessRow(
                    id: .init(pid: pid, start: sample.start), uid: sample.uid, bytes: sample.resident,
                    seconds: sample.seconds,
                    name: String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)))
        }
        return (rows, max(0, Int(actual) - rows.count))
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
    var visible = true
    var reading: Reading?
    var history: [Reading] = []
    var pressure: String? { reading?.pressure ?? eventPressure }
    var disk: Volume?
    var diskAttempted = false
    var rows: [ProcessRow] = []
    var unavailable = 0
    var processesAt: Date?
    var message: String?

    init(system: any SystemMetricsProviding = SystemProbe(), processes: any ProcessProviding = ProcessProbe()) {
        self.system = system
        self.processes = processes
    }

    func run() async {
        guard visible else {
            source?.cancel()
            source = nil
            eventPressure = nil
            return
        }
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
        while visible && !Task.isCancelled {
            await update(volume: tick % 10 == 0)
            tick += 1
            try? await Task.sleep(for: .seconds(3))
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

    func pollProcesses(active: Bool) async {
        generation += 1
        previousTime = nil
        guard active else { return }
        var first = true
        while !Task.isCancelled {
            await refreshProcesses()
            // CPU needs two readings. The second comes sooner so that the column does not stay empty.
            try? await Task.sleep(for: .seconds(first ? 1 : 5))
            first = false
        }
    }

    private func eligible(_ app: NSRunningApplication, _ row: ProcessRow) -> Bool {
        guard row.uid == getuid(), app.activationPolicy == .regular, !app.isTerminated,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            let identifier = app.bundleIdentifier, !identifier.hasPrefix("com.apple."),
            let path = app.bundleURL?.path, !path.hasPrefix("/System/"), !path.hasPrefix("/Library/")
        else { return false }
        return true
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
            if row.uid != getuid() { row.group = "Sistema / outros" }
            if let app = apps[row.id.pid] {
                row.name = app.localizedName ?? row.name
                row.appID = app.bundleIdentifier
                if app.activationPolicy == .regular { row.group = "Aplicativos" }
                row.mayQuit = eligible(app, row)
            }
            return row
        }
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

    func quit(_ row: ProcessRow) async {
        guard let app = application(row), eligible(app, row), row.mayQuit else {
            message = "O processo mudou ou não pode ser encerrado."
            return
        }
        guard app.terminate() else {
            message = "O aplicativo recusou o pedido."
            return
        }
        message = "Pedido enviado. Confira se há documentos para salvar."
        try? await Task.sleep(for: .seconds(2))
        message =
            app.isTerminated
            ? "\(row.name) foi encerrado."
            : "Ainda aberto. O aplicativo pode aguardar confirmação ou ter recusado o pedido."
        await refreshProcesses()
        let shown = message
        try? await Task.sleep(for: .seconds(8))
        if message == shown { message = nil }
    }
}
