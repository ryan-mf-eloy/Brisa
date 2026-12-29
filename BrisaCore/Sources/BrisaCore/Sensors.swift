import Foundation

/// What a temperature sensor measures. The order is the one of the interface.
public enum SensorPart: Int, CaseIterable, Sendable, Comparable {
    case cpu, gpu, chip, memory, storage, battery, power, wireless, enclosure

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var name: String {
        switch self {
        case .cpu: "Processor"
        case .gpu: "Graphics"
        case .chip: "Chip"
        case .memory: "Memory"
        case .storage: "Storage"
        case .battery: "Battery"
        case .power: "Board and power"
        case .wireless: "Wireless"
        case .enclosure: "Air and case"
        }
    }
    /// Sensors inside the silicon read a few degrees while their block is off.
    var floor: Double { self <= .chip ? 10 : 0 }
    /// The silicon has dozens of sensors a few millimeters apart. One of them can be 20 °C above the rest for a moment,
    /// so the part as a whole is the average. The other parts have one or two sensors, and the hottest one speaks.
    public var averaged: Bool { self <= .chip }
}

public struct SensorLabel: Sendable, Hashable, Identifiable {
    public enum Source: Sendable { case smc, hid }
    public let id: String
    /// Name given by the hardware. It stays visible because the friendly name is an interpretation.
    public let key: String
    public let name: String
    public let part: SensorPart
    public let source: Source
}

public struct Sensor: Sendable, Hashable, Identifiable {
    public let label: SensorLabel
    public let celsius: Double
    public var id: String { label.id }
    public init(label: SensorLabel, celsius: Double) {
        self.label = label
        self.celsius = celsius
    }
}

extension [Sensor] {
    public func hottest(_ part: SensorPart) -> Double? {
        filter { $0.label.part == part }.map(\.celsius).max()
    }
    /// The number that stands for a part. On Intel, the sensors around the processor are cooler than the cores and say
    /// little about them, so only the cores count when there are any.
    public func typical(_ part: SensorPart) -> Double? {
        let all = filter { $0.label.part == part }
        guard part.averaged else { return all.map(\.celsius).max() }
        let cores = all.filter { $0.label.name.hasPrefix("Core ") }
        let values = (cores.isEmpty ? all : cores).map(\.celsius)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

public struct Fan: Sendable, Hashable, Identifiable {
    public let id: Int
    public let rpm: Double
    /// Speeds declared by the hardware, when it does.
    public let limits: ClosedRange<Double>?
    public var name: String { "Fan \(id + 1)" }
    public init(id: Int, rpm: Double, limits: ClosedRange<Double>?) {
        self.id = id
        self.rpm = rpm
        self.limits = limits
    }
    /// Values as they come from the controller. Anything impossible is dropped, not corrected.
    public init?(id: Int, rpm: Double?, slowest: Double?, fastest: Double?) {
        guard let rpm, rpm.isFinite, (0...20_000).contains(rpm) else { return nil }
        var limits: ClosedRange<Double>?
        if let slowest, let fastest, slowest >= 0, fastest > slowest, fastest <= 20_000 { limits = slowest...fastest }
        self.init(id: id, rpm: rpm, limits: limits)
    }
}

/// How macOS describes the heat of the whole Mac. Brisa does not judge a temperature by its number.
public enum HeatState: Int, Sendable, CaseIterable, Comparable {
    case nominal, fair, serious, critical

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Elevated"
        case .serious: "High"
        case .critical: "Critical"
        }
    }
    public var guidance: String {
        switch self {
        case .nominal: "Heat is within the normal range."
        case .fair: "A little above normal. The fans may get louder."
        case .serious: "macOS may slow down to cool the Mac."
        case .critical: "macOS is slowing down. Let the Mac cool."
        }
    }
}

/// Decodes the values of the system management controller.
public enum ControllerValue {
    public static func decode(type: String, bytes: [UInt8]) -> Double? {
        let characters = Array(type)
        guard characters.count == 4 else { return nil }
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let value = Float(bitPattern: UInt32(little(bytes, 4)))
            return value.isFinite ? Double(value) : nil
        case "ui8 ": return bytes.first.map(Double.init)
        case "ui16": return bytes.count >= 2 ? Double(big(bytes, 2)) : nil
        case "ui32": return bytes.count >= 4 ? Double(big(bytes, 4)) : nil
        case "ioft": return bytes.count >= 8 ? Double(little(bytes, 8)) / 65_536 : nil
        default: break
        }
        // Fixed point: the name carries the number of whole and fraction bits, as in "sp78" and "fpe2".
        guard bytes.count >= 2, let whole = characters[2].hexDigitValue, let part = characters[3].hexDigitValue else {
            return nil
        }
        let raw = UInt16(big(bytes, 2))
        let scale = Double(1 << part)
        if type.hasPrefix("sp"), whole + part == 15 { return Double(Int16(bitPattern: raw)) / scale }
        if type.hasPrefix("fp"), whole + part == 16 { return Double(raw) / scale }
        return nil
    }
    private static func big(_ bytes: [UInt8], _ count: Int) -> UInt64 {
        bytes.prefix(count).reduce(0) { $0 << 8 | UInt64($1) }
    }
    private static func little(_ bytes: [UInt8], _ count: Int) -> UInt64 {
        bytes.prefix(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

/// Names for the sensors. Apple does not document them, so only the ones described by public sources are used:
/// the FreeBSD and Linux drivers, the Asahi Linux notes, Chromium and open tools that map the M3. The others are counted and left out.
public enum SensorCatalog {
    /// `chip` is the name of the processor. The M3 family names its performance cores in its own way.
    public static func labels(
        controller keys: [String], events: [String], appleSilicon: Bool, chip: String = ""
    ) -> [SensorLabel] {
        let present = Set(keys)
        var found = [(key: String, base: String, part: SensorPart, source: SensorLabel.Source)]()
        for key in present.sorted() {
            // "TC0p" repeats "TC0P" with another calibration.
            if let last = key.last, last.isLowercase, present.contains(key.dropLast() + last.uppercased()) { continue }
            if let (base, part) = appleSilicon ? silicon(key, chip) : intel(key) { found.append((key, base, part, .smc)) }
        }
        for name in events {
            if let (base, part) = event(name) { found.append((name, base, part, .hid)) }
        }
        // Sensors with the same name get a number, always in the same order.
        var totals = [String: Int]()
        for item in found { totals["\(item.source)" + item.base, default: 0] += 1 }
        var used = [String: Int]()
        var repeated = [String: Int]()
        return found.map { item in
            let group = "\(item.source)" + item.base
            used[group, default: 0] += 1
            repeated[item.key, default: 0] += 1
            let copy = repeated[item.key]! > 1 ? "#\(repeated[item.key]!)" : ""
            return SensorLabel(
                id: "\(item.source):" + item.key + copy, key: item.key,
                name: totals[group]! > 1 ? item.base + " \(used[group]!)" : item.base, part: item.part,
                source: item.source)
        }
    }

    /// Pairs the labels with what was read now. When both sources describe the same part, the controller wins.
    public static func sensors(_ labels: [SensorLabel], values: [String: Double]) -> [Sensor] {
        let valid = labels.compactMap { label -> Sensor? in
            guard let value = values[label.id], value.isFinite, value > label.part.floor, value <= 125 else {
                return nil
            }
            return Sensor(label: label, celsius: value)
        }
        let controlled = Set(valid.filter { $0.label.source == .smc }.map(\.label.part))
        return valid.filter { $0.label.source == .smc || $0.label.part == .chip || !controlled.contains($0.label.part) }
            .enumerated().sorted { ($0.element.label.part, $0.offset) < ($1.element.label.part, $1.offset) }
            .map(\.element)
    }

    private static func silicon(_ key: String, _ chip: String) -> (String, SensorPart)? {
        if key == "TCHP" { return ("Charge regulator", .power) }
        if key == "TW0P" { return ("Wi-Fi and Bluetooth", .wireless) }
        if key.hasPrefix("TH0") { return ("Flash storage", .storage) }
        if key.hasPrefix("TB"), key.hasSuffix("T") { return ("Battery", .battery) }
        if key.hasPrefix("Ts"), key.hasSuffix("P") { return ("Palm rest", .enclosure) }
        switch key.prefix(2) {
        case "Tp", "Te", "Ts": return ("Processor", .cpu)
        case "Tg": return ("Graphics", .gpu)
        case "Tf":
            if chip.contains("M3") {
                if key.hasPrefix("Tf0") || key.hasPrefix("Tf4") { return ("Processor", .cpu) }
                if key.hasPrefix("Tf1") || key.hasPrefix("Tf2") { return ("Graphics", .gpu) }
            }
            return ("Chip", .chip)
        case "Tm": return ("Memory", .memory)
        default: return nil
        }
    }

    private static func intel(_ key: String) -> (String, SensorPart)? {
        let c = Array(key)
        guard c.count == 4 else { return nil }
        switch key {
        case "TCGC", "TCGc": return ("Integrated graphics", .gpu)
        case "TCXC", "TCXc": return ("Processor die", .cpu)
        case "TCSA", "TCSc": return ("System agent", .chip)
        case "TPCD": return ("Platform controller", .power)
        case "TW0P": return ("Wi-Fi and Bluetooth", .wireless)
        case "Tm0P": return ("Memory controller", .memory)
        default: break
        }
        guard c[2].isNumber else { return nil }
        switch (key.prefix(2), c[3]) {
        case ("TC", "C"), ("TC", "c"): return ("Core", .cpu)
        case ("TC", "P"): return ("Processor proximity", .cpu)
        case ("TC", "D"), ("TC", "E"), ("TC", "F"): return ("Processor die", .cpu)
        case ("TC", "H"): return ("Processor heatsink", .cpu)
        case ("TG", "P"): return ("Graphics proximity", .gpu)
        case ("TG", "D"): return ("Graphics die", .gpu)
        case ("TG", "H"): return ("Graphics heatsink", .gpu)
        case ("TN", "P"), ("TN", "D"), ("TN", "H"): return ("Northbridge", .chip)
        case ("TM", "P"), ("TM", "S"): return ("Memory", .memory)
        case ("TH", _): return ("Storage", .storage)
        case ("TB", "T"): return ("Battery", .battery)
        case ("TA", "P"): return ("Ambient air", .enclosure)
        case ("Th", "H"): return ("Heatsink", .enclosure)
        case ("Ts", "P"): return ("Palm rest", .enclosure)
        case ("Tp", "P"), ("Tp", "C"): return ("Power supply", .power)
        default: return nil
        }
    }

    private static func event(_ name: String) -> (String, SensorPart)? {
        if name.hasPrefix("pACC MTR") || name.hasPrefix("eACC MTR") { return ("Processor", .cpu) }
        if name.hasPrefix("GPU MTR") { return ("Graphics", .gpu) }
        if name.hasPrefix("ANE MTR") { return ("Neural engine", .chip) }
        if name.hasPrefix("ISP MTR") { return ("Image processor", .chip) }
        if name.hasPrefix("SOC MTR") || name.hasPrefix("PMGR SOC") { return ("Chip", .chip) }
        if name.hasPrefix("NAND") { return ("Flash storage", .storage) }
        if name.hasPrefix("gas gauge battery") { return ("Battery", .battery) }
        // The calibration channel, "PMU tcal", is a constant and stays out.
        if name.hasPrefix("PMU") && name.contains("tdie") { return ("Chip", .chip) }
        if name.hasPrefix("PMU") && name.contains("tdev") { return ("Board", .power) }
        return nil
    }
}

/// What was seen since the app opened: a curve for each part and the extremes of each sensor.
public struct HeatLog: Sendable {
    public struct Point: Sendable, Identifiable {
        public let id: Date
        /// The number that stands for each part, as in the rest of the interface.
        public let values: [SensorPart: Double]
    }
    public static let window: TimeInterval = 600
    /// Longer than this without a reading, as with the window hidden, and the curve starts again.
    public static let gap: TimeInterval = 12
    public private(set) var points = [Point]()
    public private(set) var extremes = [String: ClosedRange<Double>]()
    public private(set) var since: Date?

    public init() {}

    public mutating func add(_ sensors: [Sensor], fans: [Fan], at date: Date) {
        if since == nil { since = date }
        for sensor in sensors { widen(sensor.id, sensor.celsius) }
        for fan in fans { widen("fan:\(fan.id)", fan.rpm) }
        let values = SensorPart.allCases.reduce(into: [SensorPart: Double]()) { $0[$1] = sensors.typical($1) }
        if let last = points.last, date.timeIntervalSince(last.id) > Self.gap || date <= last.id { points.removeAll() }
        guard !values.isEmpty else { return }
        points.append(Point(id: date, values: values))
        points.removeAll { date.timeIntervalSince($0.id) > Self.window }
    }
    public mutating func resetExtremes(_ sensors: [Sensor], fans: [Fan], at date: Date) {
        extremes.removeAll()
        since = date
        for sensor in sensors { widen(sensor.id, sensor.celsius) }
        for fan in fans { widen("fan:\(fan.id)", fan.rpm) }
    }
    private mutating func widen(_ id: String, _ value: Double) {
        let old = extremes[id]
        extremes[id] = min(old?.lowerBound ?? value, value)...max(old?.upperBound ?? value, value)
    }
}
