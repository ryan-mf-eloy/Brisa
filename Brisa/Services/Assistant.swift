import AppKit
import BrisaCore

enum Machine {
    static let system: String = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion)"
    }()
    static let chip: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return "Mac" }
        var name = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "Mac" }
        // Intel names carry marks and a clock that do not fit: "Intel(R) Core(TM) i7-8700B CPU @ 3.20GHz".
        let full = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
            .replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "")
        return full.components(separatedBy: " CPU @").first ?? full
    }()
}

/// Turns the readings into short lines for an assistant. No file names, addresses, serial numbers or account names.
@MainActor struct Reader {
    let monitor: Monitor
    let heat: HeatMonitor
    let network: NetworkMonitor
    var library: LibraryModel?
    var guardian: Guardian?
    var speed: SpeedTest?
    var blocker: Blocker?
    var health: @MainActor () -> [String] = { [] }
    var alerts: @MainActor () -> [AlertNote] = { [] }

    /// All the readings the person lets go, as the assistant receives them.
    func text(_ subjects: Set<ReadingKind>) -> String {
        Briefing.readings(facts(subjects), home: NSHomeDirectory(), user: NSUserName())
    }
    /// The same readings with a question, for an assistant outside Brisa.
    func text(_ subjects: Set<ReadingKind>, question: String) -> String {
        Briefing.compose(question: question, facts: facts(subjects), home: NSHomeDirectory(), user: NSUserName())
    }
    private func facts(_ subjects: Set<ReadingKind>) -> [(subject: ReadingKind, lines: [String])] {
        ReadingKind.allCases.filter(subjects.contains).map { (subject: $0, lines: lines($0)) }
    }

    func lines(_ subject: ReadingKind) -> [String] {
        switch subject {
        case .machine:
            return [
                Machine.system + ", " + Machine.chip,
                "Memory installed: " + Fmt.bytes(Int64(ProcessInfo.processInfo.physicalMemory)),
                "On for " + Self.span(ProcessInfo.processInfo.systemUptime),
            ]
        case .load: return load
        case .processes: return processes(byCPU: true, limit: 8) + processes(byCPU: false, limit: 8)
        case .temperature: return temperature
        case .health: return health()
        case .storage:
            guard let disk = monitor.disk else { return [] }
            var lines = ["\(Fmt.bytes(disk.free)) free of \(Fmt.bytes(disk.total)) on the startup disk"]
            if disk.purgeable > 0 { lines.append("macOS can release \(Fmt.bytes(disk.purgeable)) more by itself") }
            return lines
        case .cleanup: return cleanup
        case .network: return connection
        case .security: return guardian?.summary ?? []
        case .alerts: return Briefing.alerts(alerts())
        }
    }

    private static func span(_ seconds: Double) -> String {
        let hours = Int(seconds / 3600)
        return hours >= 48 ? "\(hours / 24) days" : hours >= 1 ? "\(hours) h" : "less than an hour"
    }

    private var load: [String] {
        guard let reading = monitor.reading else { return [] }
        var lines = [String]()
        if let cpu = reading.cpu { lines.append("CPU in use: " + Fmt.percent(cpu) + " of all cores") }
        let past = monitor.history.compactMap(\.cpu)
        if past.count > 10 {
            lines.append("CPU average of the last minutes: " + Fmt.percent(past.reduce(0, +) / Double(past.count)))
        }
        if let ram = reading.ram {
            lines.append("Memory in use: \(Fmt.bytes(ram)) of \(Fmt.bytes(reading.total))")
        }
        if let pressure = monitor.pressure { lines.append("Memory pressure, from macOS: " + pressure.lowercased()) }
        return lines
    }

    func processes(byCPU: Bool, limit: Int) -> [String] {
        let rows = monitor.rows.sorted { byCPU ? ($0.cpu ?? -1) > ($1.cpu ?? -1) : $0.bytes > $1.bytes }.prefix(limit)
        guard !rows.isEmpty else { return [] }
        return [byCPU ? "Highest CPU (100% is one core):" : "Highest memory:"]
            + rows.map { row in
                let app = row.owner.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
                let part = app.map { $0 == row.name ? "" : " (part of \($0))" } ?? ""
                let kind = row.group == "System" ? "macOS or another user" : row.group == "Apps" ? "app" : "background"
                return "\(row.name)\(part): CPU \(row.cpu.map(Fmt.percent) ?? "unknown"), "
                    + "\(Fmt.bytes(row.bytes)), \(kind)"
            }
    }

    private var temperature: [String] {
        guard let reading = heat.reading else { return [] }
        var lines = ["Heat level, from macOS: " + reading.state.name.lowercased()]
        if let limit = reading.speedLimit, limit < 100 { lines.append("macOS limits the processor to \(limit)%") }
        for part in reading.parts {
            guard let value = reading.typical(part), let top = reading.hottest(part) else { continue }
            lines.append(
                "\(part.name): \(Fmt.temperature(value))"
                    + (part.averaged && top - value >= 1 ? " average, hottest point \(Fmt.temperature(top))" : ""))
        }
        for fan in reading.fans {
            lines.append(fan.name + ": " + Fmt.rpm(fan.rpm) + (fan.limits.map { " of up to " + Fmt.rpm($0.upperBound) } ?? ""))
        }
        if reading.parts.isEmpty { lines.append("This Mac does not report the temperature of any known sensor") }
        return lines
    }

    private var cleanup: [String] {
        guard let library, library.canReview, !library.tiers.isEmpty else {
            return ["No scan yet, so there is nothing to say about files"]
        }
        var lines = [String]()
        for tier in Tier.allCases where tier != .protected {
            for category in tier.categories {
                guard let tally = library.tiers[tier]?[category], tally.count > 0 else { continue }
                lines.append(
                    "\(tier.label), \(category.rawValue.lowercased()): \(Fmt.items(tally.count)), \(Fmt.bytes(tally.bytes))")
            }
        }
        for group in library.owners.prefix(8) {
            lines.append("Cache of \(AppInfo.find(group.origin).name): \(Fmt.bytes(group.tally.bytes))")
        }
        return lines.isEmpty ? ["The scan found nothing to clean"] : lines
    }

    private var connection: [String] {
        guard let now = network.snapshot else { return [] }
        let open = network.route.map { $0.state == .available } ?? !now.outgoing.isEmpty
        var lines = [open ? "Connected by " + (now.physical?.title ?? "an unknown interface") : "No route to a network"]
        if let radio = now.radio {
            lines.append(
                "Wi-Fi signal: \(radio.signal) dBm, \(radio.quality.lowercased()), \(Fmt.count(Int(radio.megabits))) Mbps, "
                    + [radio.standard, radio.band].compactMap { $0 }.joined(separator: ", "))
        }
        if now.tunnels.isEmpty {
            lines.append("No VPN found")
        } else {
            for tunnel in now.tunnels {
                lines.append("VPN on: \(tunnel.name ?? "no name"), \(tunnel.whole ? "all traffic" : "only some addresses")")
            }
        }
        lines.append("DNS servers set: \(now.dns.count)")
        lines.append("IPv4: \(now.outgoing.contains { !$0.contains(":") } ? "yes" : "no")")
        lines.append("IPv6: \(now.outgoing.contains { $0.contains(":") } ? "yes" : "no")")
        if let speed = network.traffic.last {
            lines.append("Traffic now: \(Fmt.rate(speed.down)) down, \(Fmt.rate(speed.up)) up")
        }
        if let route = network.route {
            if route.costly { lines.append("macOS treats this network as metered") }
            if route.restricted { lines.append("Low Data Mode is on") }
        }
        if let last = speed?.last {
            let delay = last.latency.map { ", response \(Int($0.rounded())) ms" } ?? ""
            lines.append("Last speed test, \(Fmt.date(last.date)): \(Fmt.megabits(last.down)) down, \(Fmt.megabits(last.up)) up\(delay)")
        }
        if let blocked = blocker?.current, !blocked.isEmpty {
            lines.append("Blocked by Brisa: \(blocked.sites.count) sites and \(blocked.addresses.count) addresses")
        }
        return lines
    }
}

/// Answers an assistant that opened Brisa as a tool. There is no window and nothing is written but the answers.
enum BridgeHost {
    static func run() -> Never {
        Task.detached {
            let bridge = await make()
            while let line = readLine(strippingNewline: true) {
                guard let answer = await bridge.answer(line) else { continue }
                FileHandle.standardOutput.write(Data((answer + "\n").utf8))
            }
            exit(0)
        }
        dispatchMain()
    }

    @MainActor static func make() -> Bridge {
        let monitor = Monitor()
        let heat = HeatMonitor()
        let network = NetworkMonitor()
        let health = Health()
        // What the app leaves on this Mac is read again for each question, because this one stays open for as long as the
        // assistant. The alerts do not start here: this one may not warn anybody.
        @MainActor @Sendable func reader(_ guardian: Guardian? = nil) -> Reader {
            Reader(
                monitor: monitor, heat: heat, network: network, guardian: guardian, speed: SpeedTest(), blocker: Blocker(),
                health: { health.summary }, alerts: { Alerts().notes })
        }
        // CPU and traffic are differences between two readings.
        @Sendable func fresh(processes: Bool = false) async {
            for pass in 0..<2 {
                if pass > 0 { try? await Task.sleep(for: .milliseconds(1200)) }
                await monitor.update()
                if processes { await monitor.refreshProcesses() }
            }
        }
        @Sendable func text(_ subjects: [ReadingKind], _ guardian: Guardian? = nil) async -> String {
            await MainActor.run {
                let reader = reader(guardian)
                return subjects.map { subject in
                    let lines = reader.lines(subject)
                    // Silence is not good news: it only means that there is nothing to read.
                    let none = subject == .alerts ? "No alert is kept from the last 7 days" : "No reading available now"
                    let said = lines.isEmpty ? [none] : lines
                    return "\(subject.rawValue)\n" + said.map { "- " + $0 }.joined(separator: "\n")
                }.joined(separator: "\n\n")
            }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        return Bridge(
            version: version,
            tools: [
                .init(
                    "mac_overview", title: "Mac overview",
                    about: "How this Mac is now: model, CPU, memory, memory pressure, heat and free disk space."
                ) { _ in
                    await fresh()
                    await heat.update()
                    return await text([.machine, .load, .temperature, .storage])
                },
                .init(
                    "top_processes", title: "Top processes",
                    about: "The processes that use the most CPU or memory on this Mac now.",
                    choice: ("sort", ["cpu", "memory"])
                ) { sort in
                    await fresh(processes: true)
                    return await MainActor.run {
                        reader().processes(byCPU: sort != "memory", limit: 15).joined(separator: "\n")
                    }
                },
                .init(
                    "temperature", title: "Temperature and fans",
                    about: "Temperature of each part of this Mac, speed of the fans and the heat level macOS reports."
                ) { _ in
                    await heat.update()
                    return await text([.temperature])
                },
                .init(
                    "health", title: "Battery and disks",
                    about: "How the battery and the disks of this Mac are holding up. Without serial numbers."
                ) { _ in
                    // Read now. `start()` waits, because the app has all day.
                    if await MainActor.run(body: { health.summary.isEmpty }) { await health.update() }
                    return await text([.health])
                },
                .init(
                    "network", title: "Network",
                    about: "How this Mac is connected, the Wi-Fi signal and whether a VPN is on. Without addresses."
                ) { _ in
                    await network.update()
                    try? await Task.sleep(for: .milliseconds(1200))
                    await network.update()
                    return await text([.network])
                },
                .init(
                    "security", title: "Security",
                    about: "Which protections of macOS are on, and what the last malware scan of Brisa found."
                ) { _ in
                    let guardian = await Guardian()
                    await guardian.readShields()
                    return await text([.security], guardian)
                },
                .init(
                    "recent_alerts", title: "Recent alerts",
                    about: "What Brisa warned about in the last days: kind, title and how long ago. Without names of files or sites."
                ) { _ in await text([.alerts]) },
            ])
    }
}
