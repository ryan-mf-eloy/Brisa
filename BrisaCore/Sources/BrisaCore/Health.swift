import Foundation

/// How a part that wears out is doing. Without evidence there is no verdict at all.
public enum Verdict: Int, Codable, Comparable, Sendable {
    case good, watch, act
    public static func < (a: Verdict, b: Verdict) -> Bool { a.rawValue < b.rawValue }
}

/// A verdict with the evidence behind it and what to do about it, in plain words.
public struct Judgement: Equatable, Sendable {
    /// Nil when the part reports nothing to judge.
    public let verdict: Verdict?
    public let reason: String
    public let step: String?
    /// Worth an alert, and not only a word on the screen of health.
    public let alerts: Bool
    public init(_ verdict: Verdict?, _ reason: String, step: String? = nil, alerts: Bool = false) {
        self.verdict = verdict
        self.reason = reason
        self.step = step
        self.alerts = alerts
    }
}

/// The lists of macOS mix kinds of number, and `system_profiler` writes some of them as text.
enum Loose {
    static func number(_ value: Any?) -> Double? {
        switch value {
        case let value as Int: Double(value)
        case let value as Int64: Double(value)
        case let value as UInt64: Double(value)
        case let value as Double: value
        case let value as NSNumber: value.doubleValue
        case let value as String: Double(value.trimmingCharacters(in: CharacterSet(charactersIn: " %")))
        default: nil
        }
    }
    static func whole(_ value: Any?, _ range: ClosedRange<Int>) -> Int? {
        guard let number = number(value), number.isFinite, abs(number) < 9e15 else { return nil }
        let whole = Int(number.rounded())
        return range.contains(whole) ? whole : nil
    }
    static func flag(_ value: Any?) -> Bool? {
        if let text = value as? String { return ["true", "yes"].contains(text.lowercased()) }
        if let flag = value as? Bool { return flag }
        return number(value).map { $0 != 0 }
    }
    static func text(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

// MARK: Battery

public struct Battery: Equatable, Sendable {
    public enum Condition: Equatable, Sendable {
        case normal, service
        /// A word of macOS that Brisa does not know. It is shown as it came, and nothing is concluded from it.
        case other(String)
    }
    public enum Flow: Equatable, Sendable { case draining, charging, full, held }

    /// How much it holds now, in percent of what it was made to hold.
    public var capacity: Int?
    /// The percentage comes from macOS, as in System Settings. Otherwise it was worked out from the battery itself.
    public var official = false
    /// Milliampere hours that fit now, and when new.
    public var full, design: Int?
    public var cycles, limit: Int?
    public var condition: Condition?
    public var charge: Int?
    public var flow: Flow?
    public var plugged = false
    /// What the power adapter can give.
    public var watts: Int?
    /// Until it is full or empty, depending on the flow.
    public var minutes: Int?
    public var celsius: Double?
    public var made: Date?

    public init() {}

    /// Four sources, each one for what it knows best.
    /// - `report`: `system_profiler -json SPPowerDataType`. It has the same percentage and condition as System Settings.
    /// - `registry`: the entry `AppleSmartBattery` in the format of `ioreg -a -l`, with the entries below it.
    /// - `power`: the description of the internal battery from IOPowerSources, for what changes by the minute.
    /// - `adapter`: the details of the power adapter from IOPowerSources.
    /// - `sensor`: the temperature from the controller of the Mac, already in Celsius.
    public static func read(
        report: Data?, registry: [String: Any]?, power: [String: Any]?, adapter: [String: Any]? = nil,
        sensor: Double? = nil, appleSilicon: Bool, now: Date = Date()
    ) -> Battery? {
        let report = Report(report)
        let layers = registry.map(layers) ?? []
        // A laptop may work without its battery, and a UPS is not one.
        let absent = layers.first { $0["BatteryInstalled"] != nil }.flatMap { Loose.flag($0["BatteryInstalled"]) } == false
        guard !absent, report.battery != nil || power != nil || !layers.isEmpty else { return nil }
        func find(_ key: String, _ range: ClosedRange<Int>) -> Int? {
            layers.lazy.compactMap { Loose.whole($0[key], range) }.first
        }

        var battery = Battery()
        // On Apple Silicon `MaxCapacity` is always 100, a percentage. On Intel it is a real capacity.
        battery.full = find("AppleRawMaxCapacity", 200...30_000) ?? find("FullChargeCapacity", 200...30_000)
            ?? find("MaxCapacity", 200...30_000)
        battery.design = find("DesignCapacity", 200...30_000)
        if let capacity = report.capacity {
            battery.capacity = capacity
            battery.official = true
        } else if let design = battery.design, let now = find("NominalChargeCapacity", 200...30_000) ?? battery.full {
            battery.capacity = min(100, Int((Double(now) / Double(design) * 100).rounded()))
        }
        battery.cycles = report.cycles ?? find("CycleCount", 0...20_000)
        battery.limit = find("DesignCycleCount9C", 100...10_000) ?? Loose.whole(power?["DesignCycleCount"], 100...10_000)
        battery.condition = condition(report.health ?? Loose.text(power?["BatteryHealth"]))
        if battery.condition == nil, find("PermanentFailureStatus", 1...Int(UInt32.max)) != nil { battery.condition = .service }

        let most = Loose.number(power?["Max Capacity"]).flatMap { $0 > 0 ? $0 : nil } ?? 100
        battery.charge = Loose.number(power?["Current Capacity"]).flatMap { Loose.whole($0 / most * 100, 0...100) } ?? report.charge
        battery.plugged = Loose.text(power?["Power Source State"]).map { $0 == "AC Power" }
            ?? layers.lazy.compactMap { Loose.flag($0["ExternalConnected"]) }.first ?? report.plugged
        let charging = Loose.flag(power?["Is Charging"]) ?? layers.lazy.compactMap { Loose.flag($0["IsCharging"]) }.first ?? false
        let done = Loose.flag(power?["Is Charged"]) == true || battery.charge == 100
        battery.flow = !battery.plugged ? .draining : charging ? .charging : done ? .full : .held
        // Zero and negative numbers mean that macOS is still working it out.
        let clock = battery.flow == .draining ? "Time to Empty" : battery.flow == .charging ? "Time to Full Charge" : nil
        battery.minutes = clock.flatMap { Loose.whole(power?[$0], 1...2880) }
        if battery.plugged {
            let details = layers.lazy.compactMap { $0["AdapterDetails"] as? [String: Any] }.first
            battery.watts = Loose.whole(adapter?["Watts"], 1...500) ?? Loose.whole(details?["Watts"], 1...500) ?? report.watts
        }
        battery.celsius = sensor
        // Hundredths of a degree on Apple Silicon. The sources disagree about Intel, so there only the sensor counts.
        if sensor == nil, appleSilicon { battery.celsius = find("Temperature", 1...8000).map { Double($0) / 100 } }
        battery.made = layers.lazy.compactMap { Loose.whole($0["ManufactureDate"], 1...Int(9e14)) }.first.flatMap { made($0, now: now) }
        return battery
    }

    /// The same key moved from one place to another between versions of macOS. The outermost one wins.
    private static func layers(_ entry: [String: Any]) -> [[String: Any]] {
        let below = (entry["IORegistryEntryChildren"] as? [[String: Any]] ?? []).flatMap(layers)
        return [entry, entry["BatteryData"] as? [String: Any]].compactMap { $0 } + below
    }

    static func condition(_ word: String?) -> Condition? {
        guard let word = Loose.text(word) else { return nil }
        switch word.lowercased() {
        case "good", "normal": return .normal
        case "fair", "poor", "check battery", "service recommended", "service battery", "replace soon", "replace now",
            "permanent battery failure":
            return .service
        default: return .other(word)
        }
    }

    /// Day of manufacture, when the battery says it in one of the two known formats.
    static func made(_ raw: Int, now: Date) -> Date? {
        var year = 1980 + raw >> 9
        var month = raw >> 5 & 15
        var day = raw & 31
        if raw > 0xFFFF {
            // Six digits written as text in the bytes of the number, with the years counted from 1992.
            let digits = (0..<6).map { (raw >> ($0 * 8) & 255) - 48 }
            guard raw >> 48 == 0, digits.allSatisfy({ (0...9).contains($0) }) else { return nil }
            year = 1992 + digits[0] * 10 + digits[1]
            month = digits[2] * 10 + digits[3]
            day = digits[4] * 10 + digits[5]
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard year >= 2008, (1...12).contains(month), (1...31).contains(day),
            let date = calendar.date(from: DateComponents(year: year, month: month, day: day)), date <= now
        else { return nil }
        return date
    }

    /// Below this share of the capacity when new, Apple itself calls a battery worn.
    public static let worn = 80

    public var judgement: Judgement {
        if condition == .service {
            return Judgement(
                .act, "macOS recommends service.",
                step: "The Mac still works, for less time without the adapter. Apple or an authorized shop can replace the battery.",
                alerts: true)
        }
        if let capacity, capacity < Self.worn {
            return Judgement(
                .watch, "It holds less than \(Self.worn)% of what it did when new.",
                step: "Normal with use. Think of a new battery when the time away from the adapter gets short.")
        }
        if let cycles, let limit, cycles >= limit {
            return Judgement(
                .watch, "It passed the \(limit) cycles it was made for.",
                step: "It can go on working. Think of a new battery when the time away from the adapter gets short.")
        }
        switch condition {
        case .normal: return Judgement(.good, "macOS says that its condition is normal.")
        case .other(let word): return Judgement(nil, "macOS says: \(word).")
        default: break
        }
        return capacity == nil
            ? Judgement(nil, "macOS does not say how this battery is.")
            : Judgement(.good, "It holds most of what it did when new.")
    }

    /// The part of `system_profiler` that matters, whatever the order of its sections.
    private struct Report {
        var battery: [String: Any]?
        var capacity, cycles, charge, watts: Int?
        var health: String?
        var plugged = false
        init(_ data: Data?) {
            guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let sections = root["SPPowerDataType"] as? [[String: Any]]
            else { return }
            battery = sections.first { $0["sppower_battery_health_info"] != nil || $0["sppower_battery_charge_info"] != nil }
            let health = battery?["sppower_battery_health_info"] as? [String: Any]
            capacity = Loose.whole(health?["sppower_battery_health_maximum_capacity"], 1...100)
            cycles = Loose.whole(health?["sppower_battery_cycle_count"], 0...20_000)
            self.health = Loose.text(health?["sppower_battery_health"])
            let charge = battery?["sppower_battery_charge_info"] as? [String: Any]
            self.charge = Loose.whole(charge?["sppower_battery_state_of_charge"], 0...100)
            let adapter = sections.first { $0["sppower_battery_charger_connected"] != nil }
            plugged = Loose.flag(adapter?["sppower_battery_charger_connected"]) ?? false
            watts = Loose.whole(adapter?["sppower_ac_charger_watts"], 1...500)
        }
    }
}

// MARK: Disks

/// One physical disk, inside or outside the Mac.
public struct Drive: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case ssd, hard, unknown }
    public enum Smart: Equatable, Sendable { case verified, failing, silent }

    /// Name of the device for this session, as disk0.
    public let id: String
    public var model: String
    public var kind = Kind.unknown
    public var bus = ""
    public var inside = false
    public var size: Int64 = 0
    /// Names of the volumes the person sees in the Finder.
    public var volumes = [String]()
    public var smart = Smart.silent
    /// macOS asked it and had no answer in time. Only its size and its volumes are known.
    public var mute = false
    /// The same disk on another day. It is a digest, so that the record does not keep who the disk is.
    public var key = ""

    // What the disk counts about itself. Any of them may be missing.
    /// Share of the planned life already used. It may pass 100.
    public var used: Int?
    public var spare, floor: Int?
    public var written, read: Int64?
    public var hours, starts, cuts, errors: Int?
    public var celsius: Double?

    public init(id: String, model: String) {
        self.id = id
        self.model = model
    }

    public var life: Int? { used.map { max(0, 100 - $0) } }
    /// It says something about its wear, besides being well or not.
    public var speaks: Bool { used != nil || written != nil || hours != nil }

    /// Identifiers of the physical disks in `diskutil list -plist physical`.
    public static func identifiers(_ list: Data) -> [String] {
        let root = plist(list)
        return (root?["WholeDisks"] as? [String] ?? []).filter { $0.wholeMatch(of: /disk[0-9]+/) != nil }
    }

    /// - `info`: `diskutil info -plist disk0`.
    /// - `list`: `diskutil list -plist`, for the volumes.
    public static func read(info: Data, list: Data? = nil) -> Drive? {
        guard let info = plist(info), let id = Loose.text(info["DeviceIdentifier"]) else { return nil }
        let bus = Loose.text(info["BusProtocol"]) ?? ""
        let size = Int64(Loose.whole(info["TotalSize"] ?? info["Size"], 0...Int(9e15)) ?? 0)
        // An image is a file on another disk, and an empty card reader has no size.
        guard Loose.text(info["VirtualOrPhysical"]) != "Virtual", bus != "Disk Image", size > 0 else { return nil }
        var name = Loose.text(info["MediaName"]) ?? Loose.text(info["IORegistryEntryName"]) ?? "Disk"
        if name.hasSuffix(" Media"), name.count > 6 { name.removeLast(6) }
        var drive = Drive(id: id, model: name)
        drive.bus = bus
        drive.size = size
        drive.inside = Loose.flag(info["Internal"]) ?? false
        drive.kind = Loose.flag(info["SolidState"]).map { $0 ? .ssd : .hard } ?? .unknown
        switch Loose.text(info["SMARTStatus"]) {
        case "Verified": drive.smart = .verified
        case "Failing": drive.smart = .failing
        default: break
        }
        drive.count(info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:])
        let root = list.flatMap(plist)
        let parts = root?["AllDisksAndPartitions"] as? [[String: Any]] ?? []
        let mine = parts.first { $0["DeviceIdentifier"] as? String == id }?["Partitions"] as? [[String: Any]] ?? []
        drive.volumes = volumes(mine, id: id, all: parts)
        let mark = mine.compactMap { $0["DiskUUID"] as? String }.first ?? ""
        drive.key = digest([name, String(size), mark].joined(separator: "|"))
        return drive
    }

    /// A disk that is in the list and did not answer the question about itself. It stays in sight.
    public static func unanswered(_ id: String, list: Data?) -> Drive {
        var drive = Drive(id: id, model: "Disk")
        drive.mute = true
        let parts = list.flatMap(plist)?["AllDisksAndPartitions"] as? [[String: Any]] ?? []
        let whole = parts.first { $0["DeviceIdentifier"] as? String == id }
        drive.size = Int64(Loose.whole(whole?["Size"], 0...Int(9e15)) ?? 0)
        drive.volumes = volumes(whole?["Partitions"] as? [[String: Any]] ?? [], id: id, all: parts)
        return drive
    }

    /// The names follow the health log of NVMe, which every maker fills in the same way. The big counters have two halves.
    private mutating func count(_ log: [String: Any]) {
        func counter(_ key: String) -> Int? {
            Loose.whole(log[key + "_1"], 1...Int(9e15)) == nil ? Loose.whole(log[key + "_0"] ?? log[key], 0...Int(9e15)) : nil
        }
        /// In thousands of blocks of 512 bytes.
        func bytes(_ key: String) -> Int64? {
            counter(key).flatMap { units in
                let (bytes, over) = Int64(units).multipliedReportingOverflow(by: 512_000)
                return over ? nil : bytes
            }
        }
        // Some adapters answer with an empty page. A disk at zero kelvin with no spare space is not a reading.
        let kelvin = Loose.whole(log["TEMPERATURE"], 1...1000)
        let spare = Loose.whole(log["AVAILABLE_SPARE"], 0...100)
        guard kelvin != nil || (spare ?? 0) > 0 else { return }
        self.spare = spare
        floor = Loose.whole(log["AVAILABLE_SPARE_THRESHOLD"], 0...100)
        used = Loose.whole(log["PERCENTAGE_USED"], 0...255)
        written = bytes("DATA_UNITS_WRITTEN")
        read = bytes("DATA_UNITS_READ")
        hours = counter("POWER_ON_HOURS")
        starts = counter("POWER_CYCLES")
        cuts = counter("UNSAFE_SHUTDOWNS")
        errors = counter("MEDIA_ERRORS")
        celsius = kelvin.flatMap { (233...393).contains($0) ? Double($0) - 273.15 : nil }
    }

    /// The volumes with a place in the Finder. In APFS they live in a container made from one or more parts of disks.
    private static func volumes(_ mine: [[String: Any]], id: String, all: [[String: Any]]) -> [String] {
        let parts = Set(mine.compactMap { $0["DeviceIdentifier"] as? String } + [id])
        let containers = all.filter { disk in
            (disk["APFSPhysicalStores"] as? [[String: Any]] ?? []).contains {
                ($0["DeviceIdentifier"] as? String).map(parts.contains) == true
            }
        }
        // A disk without partitions has its only volume in itself.
        let whole = all.filter { $0["DeviceIdentifier"] as? String == id }
        let found = mine + whole + containers.flatMap { $0["APFSVolumes"] as? [[String: Any]] ?? [] }
        var names = [String]()
        for volume in found {
            guard let place = volume["MountPoint"] as? String, place == "/" || place.hasPrefix("/Volumes/"),
                let name = Loose.text(volume["VolumeName"]), !names.contains(name)
            else { continue }
            if place == "/" { names.insert(name, at: 0) } else { names.append(name) }
        }
        return names
    }

    private static func plist(_ data: Data) -> [String: Any]? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// Short and one way (FNV-1a). It only has to tell a few disks of one person apart.
    static func digest(_ text: String) -> String {
        let hash = text.utf8.reduce(UInt64(0xCBF2_9CE4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// From here on, the planned life is almost over.
    public static let late = 80

    /// The most serious of what was found, or that nothing was.
    public var judgement: Judgement {
        if mute {
            return Judgement(.watch, "The disk did not answer.", step: "Back up what matters on it, and look at it again in a while.")
        }
        // Between two of the same weight, the one that cannot wait.
        let found = [failure, reserve, wear, damage].compactMap { $0 }
        let worst = found.compactMap(\.verdict).max()
        let serious = found.filter { $0.verdict == worst }
        if let first = serious.first(where: \.alerts) ?? serious.first { return first }
        if smart == .verified { return Judgement(.good, "The disk reports no problem.") }
        if used != nil { return Judgement(.good, "Nothing wrong in what the disk reports.") }
        return Judgement(
            nil, bus == "USB" ? "Most USB disks do not pass their health to macOS." : "This disk does not report its health to macOS.",
            step: "Keep a backup of what matters on it.")
    }

    private static let leave = "Back up now, and replace the disk as soon as you can."
    private static let plan = "Keep a backup up to date and plan a new disk. Many go on working for long."

    private var failure: Judgement? {
        smart == .failing ? Judgement(.act, "The disk says that it is failing.", step: Self.leave, alerts: true) : nil
    }
    private var reserve: Judgement? {
        guard let spare, let floor, spare < floor else { return nil }
        // Apple puts this limit at 99, so there the first replaced block is not yet an emergency.
        return spare < 50
            ? Judgement(.act, "Only \(spare)% of its spare space is left.", step: Self.leave, alerts: true)
            : Judgement(.watch, "Its spare space is at \(spare)%, below the limit of the maker.", step: Self.plan)
    }
    private var wear: Judgement? {
        guard let used, used >= Self.late else { return nil }
        return used >= 100
            ? Judgement(.act, "It used all the life its maker planned.", step: Self.plan, alerts: true)
            : Judgement(.watch, "It used \(used)% of the life its maker planned.", step: Self.plan, alerts: true)
    }
    private var damage: Judgement? {
        guard let errors, errors > 0 else { return nil }
        return Judgement(
            .watch, "It counted " + (errors == 1 ? "1 error" : "\(errors) errors") + " that it could not correct.",
            step: "Keep a backup up to date. If the number grows, replace the disk.")
    }
}

// MARK: Over time

/// A line a day about what wears out slowly, so that later the person sees how it changed. No names and no numbers of
/// series, only on this Mac.
public struct HealthLog: Codable, Equatable, Sendable {
    public struct Wear: Codable, Equatable, Sendable {
        public var used: Int?
        public var written: Int64?
    }
    public struct Entry: Codable, Equatable, Sendable {
        /// Days since 1970, in universal time.
        public let day: Int
        public var capacity, cycles: Int?
        public var disks = [String: Wear]()
        public var date: Date { Date(timeIntervalSince1970: Double(day) * 86400) }
    }
    public struct Point: Equatable, Sendable {
        public let day, value: Int
        public var date: Date { Date(timeIntervalSince1970: Double(day) * 86400) }
    }

    public private(set) var entries = [Entry]()
    /// The last verdict of each part, and the last one that deserved an alert, so that the same news is given once.
    public private(set) var verdicts = [String: Verdict]()
    public private(set) var alarms = [String: Verdict]()

    public init() {}

    static func day(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 86400).rounded(.down)) }

    /// Keeps the first reading of each day, and disks that were connected later. True when something changed.
    @discardableResult public mutating func add(_ battery: Battery?, _ drives: [Drive], at date: Date) -> Bool {
        let old = entries
        let day = Self.day(date)
        // The record began after today, so it is the clock of now that is wrong, as after a battery that ran out.
        if let first = entries.first, entries.count > 1, day < first.day { return false }
        // A few days ahead, or days more than a year away, came from a clock that was wrong. Many days are the past of the
        // disk, and today waits for them.
        let ahead = entries.filter { $0.day > day }
        if ahead.count > 7, let last = ahead.last, last.day - day < 400 { return false }
        entries.removeAll { $0.day > day }
        var entry = entries.last?.day == day ? entries.removeLast() : Entry(day: day)
        entry.capacity = entry.capacity ?? battery?.capacity
        entry.cycles = entry.cycles ?? battery?.cycles
        for drive in drives where drive.speaks && entry.disks[drive.key] == nil {
            entry.disks[drive.key] = Wear(used: drive.used, written: drive.written)
        }
        if entry.capacity != nil || entry.cycles != nil || !entry.disks.isEmpty { entries.append(entry) }
        thin(day)
        return entries != old
    }

    /// One line a week is enough for what is older than six months.
    private mutating func thin(_ today: Int) {
        guard entries.count > 180 else { return }
        var week = -1
        entries = entries.filter { entry in
            guard today - entry.day > 180 else { return true }
            defer { week = entry.day / 7 }
            return entry.day / 7 != week
        }
        if entries.count > 700 { entries.removeFirst(entries.count - 700) }
    }

    /// True once for each change of verdict, and once when the same verdict gets a reason that deserves an alert. A part that
    /// stopped answering keeps the last one.
    public mutating func isNews(_ part: String, _ judgement: Judgement) -> Bool {
        guard let verdict = judgement.verdict else { return false }
        let alarm = judgement.alerts ? verdict : nil
        guard verdicts[part] != verdict || (alarm != nil && alarms[part] != alarm) else { return false }
        verdicts[part] = verdict
        alarms[part] = alarm
        return true
    }

    /// The capacity of the battery, day by day. Nil until two weeks can be seen.
    public var capacity: [Point]? {
        enough(entries.compactMap { entry in entry.capacity.map { Point(day: entry.day, value: $0) } })
    }
    /// The life left in a disk, day by day.
    public func life(_ key: String) -> [Point]? {
        enough(entries.compactMap { entry in entry.disks[key]?.used.map { Point(day: entry.day, value: max(0, 100 - $0)) } })
    }
    private func enough(_ points: [Point]) -> [Point]? {
        guard points.count >= 4, let first = points.first, let last = points.last, last.day - first.day >= 14 else { return nil }
        return points
    }

    /// Bytes written to a disk per day, in the last month or in what there is of it. Nil in the first week.
    public func pace(_ key: String) -> Int64? {
        guard let last = entries.last(where: { $0.disks[key]?.written != nil }), let end = last.disks[key]?.written,
            let first = entries.first(where: { $0.disks[key]?.written != nil && last.day - $0.day <= 30 }),
            let start = first.disks[key]?.written, last.day - first.day >= 7, end >= start
        else { return nil }
        return (end - start) / Int64(last.day - first.day)
    }
}
