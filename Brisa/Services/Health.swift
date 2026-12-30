import BrisaCore
import Foundation
import IOKit
import IOKit.ps
import Observation

struct HealthReading: Sendable {
    let date: Date
    let battery: Battery?
    let drives: [Drive]
    /// Invented by a test. The screen says so.
    var sample = false
    /// Only a test brings its own past.
    var log: HealthLog?
}

protocol HealthProviding: Sendable {
    /// Everything, or only what changes by the minute, which costs almost nothing.
    func read(whole: Bool, sensor: Double?) async -> HealthReading
}

/// Asks macOS about the battery and the disks. No administrator, nothing installed and nothing written.
actor HealthProbe: HealthProviding {
    private var report: Data?
    private var drives = [Drive]()

    func read(whole: Bool, sensor: Double?) async -> HealthReading {
        if whole {
            async let report = Self.ask("/usr/sbin/system_profiler", ["-json", "-timeout", "20", "SPPowerDataType"])
            drives = await Self.disks()
            self.report = await report
        }
        let (power, adapter) = Self.power()
        let battery = Battery.read(
            report: report, registry: Self.registry(), power: power, adapter: adapter, sensor: sensor,
            appleSilicon: Self.appleSilicon)
        return HealthReading(date: Date(), battery: battery, drives: drives)
    }

    private static func disks() async -> [Drive] {
        guard let physical = await ask("/usr/sbin/diskutil", ["list", "-plist", "physical"]) else { return [] }
        let all = await ask("/usr/sbin/diskutil", ["list", "-plist"])
        var found = [Drive]()
        for id in Drive.identifiers(physical).prefix(24) {
            if let info = await ask("/usr/sbin/diskutil", ["info", "-plist", id]) {
                if let drive = Drive.read(info: info, list: all) { found.append(drive) }
            } else if !Task.isCancelled {
                // Taken out of the Mac in the meantime, or still here and silent.
                let now = await ask("/usr/sbin/diskutil", ["list", "-plist", "physical"])
                if now.map({ Drive.identifiers($0).contains(id) }) ?? true { found.append(.unanswered(id, list: all)) }
            }
        }
        // The one with macOS first, then the others inside the Mac.
        return found.enumerated().sorted { a, b in
            a.element.inside == b.element.inside ? a.offset < b.offset : a.element.inside
        }.map(\.element)
    }

    /// A disk that is failing may never answer, and the others should not wait for it.
    private static func ask(_ program: String, _ arguments: [String]) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                let answer = await Command.run(program, arguments)
                return answer.status == 0 ? Data(answer.out.utf8) : nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(25))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// The battery inside the Mac and the power adapter. A UPS is another kind of source.
    private static func power() -> ([String: Any]?, [String: Any]?) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return (nil, nil) }
        let sources = list.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] }
        let battery = sources.first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
        return (battery, IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any])
    }

    /// The entry of the battery and the ones right below it, in the format of `ioreg -a`.
    private static func registry() -> [String: Any]? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        var tree = properties(entry)
        var below = [[String: Any]]()
        var children = io_iterator_t()
        if IORegistryEntryGetChildIterator(entry, kIOServicePlane, &children) == KERN_SUCCESS {
            while case let child = IOIteratorNext(children), child != 0 {
                below.append(properties(child))
                IOObjectRelease(child)
            }
            IOObjectRelease(children)
        }
        tree["IORegistryEntryChildren"] = below
        return tree
    }
    private static func properties(_ entry: io_registry_entry_t) -> [String: Any] {
        var values: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &values, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
        return values?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    private static let appleSilicon: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }()
}

/// How the parts that wear out are doing: the battery and the disks.
@MainActor @Observable final class Health {
    private(set) var reading: HealthReading?
    private(set) var log = HealthLog()
    private(set) var busy = false
    /// When the disks and the report of the battery were read, which takes a moment and is rare.
    private(set) var checked: Date?

    private let probe: any HealthProviding
    /// Nil keeps nothing on the disk.
    private let file: URL?
    private var loop: Task<Void, Never>?

    /// The temperature of the battery on the Temperature screen, so that both say the same.
    @ObservationIgnored var sensor: () -> Double? = { nil }
    @ObservationIgnored var alert: (AlertKind, AlertLevel, String, String) -> Void = { _, _, _, _ in }

    static var place: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Brisa/health.json")
    }

    init(probe: (any HealthProviding)? = nil, file: URL? = nil) {
        #if DEBUG
            self.probe = probe ?? SampleHealth.requested ?? HealthProbe()
        #else
            self.probe = probe ?? HealthProbe()
        #endif
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(HealthLog.self, from: data) {
            log = saved
        }
    }

    var battery: Battery? { reading?.battery }
    var drives: [Drive] { reading?.drives ?? [] }
    /// The most serious verdict of all the parts. Nil when none of them says anything.
    var worst: Verdict? { ([battery?.judgement.verdict] + drives.map(\.judgement.verdict)).compactMap { $0 }.max() }

    /// Called once, when the app opens. A few times a day is enough for what changes in months.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(40))
            while !Task.isCancelled {
                await self?.update()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    /// While the screen shows. The charge moves by the minute, and the rest is read again only when it is old.
    func watch() async {
        while !Task.isCancelled {
            await update(whole: isOld)
            try? await Task.sleep(for: .seconds(10))
        }
    }

    /// For the overview, which only needs to know the last conclusion.
    func refresh() async {
        if isOld { await update() }
    }
    private var isOld: Bool { checked.map { Date().timeIntervalSince($0) > 900 } ?? true }

    func update(whole: Bool = true) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let next = await probe.read(whole: whole, sensor: sensor())
        // Leaving the screen stops the programs half way. What they said until then is not a reading.
        guard !Task.isCancelled || !whole else { return }
        reading = next
        guard whole else { return }
        checked = next.date
        if next.sample {
            // Invented values never reach the record of the person or the alerts.
            log = next.log ?? log
        } else {
            remember(next)
        }
    }

    /// One line a day in the record, and an alert when a verdict changes to one that cannot wait.
    private func remember(_ reading: HealthReading) {
        var changed = log.add(reading.battery, reading.drives, at: reading.date)
        if let battery = reading.battery {
            let judgement = battery.judgement
            if log.isNews("battery", judgement) {
                changed = true
                tell(.battery, "The battery needs service", judgement)
            }
        }
        // Without an answer, nobody knows which disk it is on another day.
        for drive in reading.drives where !drive.mute {
            let judgement = drive.judgement
            if log.isNews(drive.key, judgement) {
                changed = true
                tell(.drive, drive.smart == .failing ? "\(drive.title) is failing" : "\(drive.title) is wearing out", judgement)
            }
        }
        if changed { save() }
    }
    private func tell(_ kind: AlertKind, _ title: String, _ judgement: Judgement) {
        guard judgement.alerts, let verdict = judgement.verdict else { return }
        let text = [judgement.reason, judgement.step].compactMap { $0 }.joined(separator: " ")
        alert(kind, kind == .drive && verdict == .act ? .urgent : .warning, title, text)
    }

    /// Only the person of this account can open it.
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(log) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Short lines for the assistants. No numbers of series and no names of volumes, which may be names of people.
    var summary: [String] {
        guard let reading else { return [] }
        return [reading.battery.map(Self.line) ?? "This Mac has no battery"] + reading.drives.map(Self.line)
    }

    private static func line(_ battery: Battery) -> String {
        var parts = [String]()
        if let capacity = battery.capacity { parts.append("\(capacity)% of its capacity when new" + (battery.official ? "" : " (estimate)")) }
        if let cycles = battery.cycles { parts.append(battery.limit.map { "\(cycles) of \($0) cycles" } ?? "\(cycles) cycles") }
        if let condition = battery.condition { parts.append("condition \(condition.name.lowercased())") }
        if let charge = battery.charge { parts.append("\(charge)% charged") }
        if let flow = battery.flow { parts.append(flow.name.lowercased()) }
        if let celsius = battery.celsius { parts.append(Fmt.temperature(celsius)) }
        return "Battery: " + (parts.isEmpty ? "nothing reported" : parts.joined(separator: ", "))
    }

    private static func line(_ drive: Drive) -> String {
        var parts = [drive.kind.name, Fmt.bytes(drive.size), drive.place]
        parts.append(drive.judgement.verdict == nil ? "health not reported" : drive.judgement.reason.trimmingCharacters(in: ["."]))
        if let used = drive.used { parts.append("\(used)% of its planned life used") }
        if let written = drive.written { parts.append(Fmt.bytes(written) + " written") }
        if let errors = drive.errors { parts.append("\(errors) errors not corrected") }
        if let celsius = drive.celsius { parts.append(Fmt.temperature(celsius)) }
        return "Disk \(drive.model): " + parts.joined(separator: ", ")
    }
}

// MARK: Words

extension Battery.Condition {
    var name: String {
        switch self {
        case .normal: "Normal"
        case .service: "Service recommended"
        case .other(let word): word
        }
    }
}

extension Battery.Flow {
    var name: String {
        switch self {
        case .draining: "On battery"
        case .charging: "Charging"
        case .full: "Charged"
        case .held: "Plugged in, not charging"
        }
    }
}

extension Drive.Kind {
    var name: String {
        switch self {
        case .ssd: "SSD"
        case .hard: "Hard disk"
        case .unknown: "Disk"
        }
    }
}

extension Drive {
    /// The name in the Finder, which people know better than the model.
    var title: String { volumes.first ?? model }
    var place: String {
        if mute { return "No answer" }
        if inside { return "Built in" }
        switch bus {
        case "PCI-Express": return "Thunderbolt"
        case "Secure Digital": return "SD card"
        case "": return "External"
        default: return bus
        }
    }
}

#if DEBUG
    /// Invented values for the pictures, because the test machines have no battery and their disks report nothing. Only
    /// Debug builds have this code, it needs a variable set by the test, and the screen says that the data is for testing.
    struct SampleHealth: HealthProviding {
        let name: String
        static var requested: (any HealthProviding)? {
            ProcessInfo.processInfo.environment["BRISA_TEST_HEALTH"].map(SampleHealth.init)
        }

        func read(whole: Bool, sensor: Double?) async -> HealthReading {
            let worn = name == "worn"
            let battery = name == "desktop" ? nil : battery(worn)
            let drives = worn ? [Self.inside(12), Self.fast, Self.silent, Self.failing] : [Self.inside(3)]
            return HealthReading(date: Date(), battery: battery, drives: drives, sample: true, log: whole && name != "fresh" ? past(battery, drives) : nil)
        }

        private func battery(_ worn: Bool) -> Battery {
            var battery = Battery()
            battery.capacity = worn ? 74 : 91
            battery.official = true
            battery.design = 6249
            battery.full = worn ? 4530 : 5689
            battery.cycles = worn ? 1012 : 287
            battery.limit = 1000
            battery.condition = worn ? .service : .normal
            battery.charge = worn ? 43 : 76
            battery.plugged = !worn
            battery.flow = worn ? .draining : .charging
            battery.watts = worn ? nil : 67
            battery.minutes = worn ? 118 : 72
            battery.celsius = 31.4
            battery.made = Date(timeIntervalSinceNow: (worn ? -1900 : -760) * 86400)
            return battery
        }

        private static func drive(_ number: Int, _ model: String, _ volume: String, _ gigabytes: Int64) -> Drive {
            var drive = Drive(id: "disk\(number)", model: model)
            drive.volumes = [volume]
            drive.size = gigabytes * 1_000_000_000
            drive.key = "sample-\(number)"
            return drive
        }
        private static func inside(_ used: Int) -> Drive {
            var drive = drive(0, "APPLE SSD AP1024Z", "Macintosh HD", 995)
            drive.kind = .ssd
            drive.bus = "Apple Fabric"
            drive.inside = true
            drive.smart = .verified
            (drive.used, drive.spare, drive.floor) = (used, 100, 99)
            (drive.written, drive.read) = (Int64(used) * 9_400_000_000_000, Int64(used) * 14_100_000_000_000)
            (drive.hours, drive.starts, drive.cuts, drive.errors) = (used * 460, 312, 17, 0)
            drive.celsius = 34.2
            return drive
        }
        private static var fast: Drive {
            var drive = drive(4, "Samsung SSD 990 PRO 2TB", "Projects", 2_000)
            drive.kind = .ssd
            drive.bus = "PCI-Express"
            drive.smart = .verified
            (drive.used, drive.spare, drive.floor) = (91, 64, 10)
            (drive.written, drive.read) = (1_104_000_000_000_000, 846_000_000_000_000)
            (drive.hours, drive.starts, drive.cuts, drive.errors) = (18_240, 901, 143, 2)
            drive.celsius = 47.8
            return drive
        }
        private static var silent: Drive {
            var drive = drive(5, "Elements 25A3", "Backup", 4_001)
            drive.bus = "USB"
            return drive
        }
        private static var failing: Drive {
            var drive = drive(6, "ST2000DM008-2FR102", "Archive", 2_000)
            drive.kind = .hard
            drive.bus = "SATA"
            drive.smart = .failing
            return drive
        }

        /// Eight months of a line a week.
        private func past(_ battery: Battery?, _ drives: [Drive]) -> HealthLog {
            var log = HealthLog()
            for week in stride(from: 34, to: 0, by: -1) {
                var old = battery
                old?.capacity = battery?.capacity.map { $0 + week / 5 + (week % 9 == 4 ? 1 : 0) }
                let disks = drives.map { drive in
                    var disk = drive
                    disk.used = drive.used.map { max(0, $0 - week / 12) }
                    disk.written = drive.written.map { max(0, $0 - Int64(week) * 7 * 41_000_000_000) }
                    return disk
                }
                log.add(old, disks, at: Date(timeIntervalSinceNow: Double(-week) * 7 * 86400))
            }
            return log
        }
    }
#endif
