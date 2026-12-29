import Foundation

/// What a temperature sensor measures. The order is the one of the interface.
public enum SensorPart: Int, CaseIterable, Sendable, Comparable {
    case cpu, gpu, chip, memory, storage, battery, power, wireless, enclosure

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    public var name: String {
        switch self {
        case .cpu: "Processador"
        case .gpu: "Gráficos"
        case .chip: "Chip"
        case .memory: "Memória"
        case .storage: "Armazenamento"
        case .battery: "Bateria"
        case .power: "Placa e energia"
        case .wireless: "Rede sem fio"
        case .enclosure: "Ar e gabinete"
        }
    }
    /// Sensors inside the silicon read a few degrees while their block is off.
    var floor: Double { self <= .chip ? 10 : 0 }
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

public struct Fan: Sendable, Hashable, Identifiable {
    public let id: Int
    public let rpm: Double
    /// Speeds declared by the hardware, when it does.
    public let limits: ClosedRange<Double>?
    public var name: String { "Ventoinha \(id + 1)" }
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
        case .fair: "Elevada"
        case .serious: "Alta"
        case .critical: "Crítica"
        }
    }
    public var guidance: String {
        switch self {
        case .nominal: "O macOS considera o calor dentro do normal."
        case .fair: "Um pouco acima do normal. As ventoinhas podem ficar mais audíveis."
        case .serious: "O macOS pode reduzir o desempenho para esfriar o Mac."
        case .critical: "O macOS está reduzindo o desempenho. Deixe o Mac esfriar."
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
        if key == "TCHP" { return ("Regulador de carga", .power) }
        if key == "TW0P" { return ("Wi-Fi e Bluetooth", .wireless) }
        if key.hasPrefix("TH0") { return ("Memória flash", .storage) }
        if key.hasPrefix("TB"), key.hasSuffix("T") { return ("Bateria", .battery) }
        if key.hasPrefix("Ts"), key.hasSuffix("P") { return ("Apoio das mãos", .enclosure) }
        switch key.prefix(2) {
        case "Tp", "Te", "Ts": return ("Processador", .cpu)
        case "Tg": return ("Gráficos", .gpu)
        case "Tf":
            if chip.contains("M3") {
                if key.hasPrefix("Tf0") || key.hasPrefix("Tf4") { return ("Processador", .cpu) }
                if key.hasPrefix("Tf1") || key.hasPrefix("Tf2") { return ("Gráficos", .gpu) }
            }
            return ("Chip", .chip)
        case "Tm": return ("Memória", .memory)
        default: return nil
        }
    }

    private static func intel(_ key: String) -> (String, SensorPart)? {
        let c = Array(key)
        guard c.count == 4 else { return nil }
        switch key {
        case "TCGC", "TCGc": return ("Gráficos integrados", .gpu)
        case "TCXC", "TCXc": return ("Processador, interior", .cpu)
        case "TCSA", "TCSc": return ("Agente do sistema", .chip)
        case "TPCD": return ("Controlador da placa", .power)
        case "TW0P": return ("Wi-Fi e Bluetooth", .wireless)
        case "Tm0P": return ("Controlador de memória", .memory)
        default: break
        }
        guard c[2].isNumber else { return nil }
        switch (key.prefix(2), c[3]) {
        case ("TC", "C"), ("TC", "c"): return ("Núcleo", .cpu)
        case ("TC", "P"): return ("Processador, proximidade", .cpu)
        case ("TC", "D"), ("TC", "E"), ("TC", "F"): return ("Processador, interior", .cpu)
        case ("TC", "H"): return ("Processador, dissipador", .cpu)
        case ("TG", "P"): return ("Gráficos, proximidade", .gpu)
        case ("TG", "D"): return ("Gráficos, interior", .gpu)
        case ("TG", "H"): return ("Gráficos, dissipador", .gpu)
        case ("TN", "P"), ("TN", "D"), ("TN", "H"): return ("Ponte norte", .chip)
        case ("TM", "P"), ("TM", "S"): return ("Memória", .memory)
        case ("TH", _): return ("Armazenamento", .storage)
        case ("TB", "T"): return ("Bateria", .battery)
        case ("TA", "P"): return ("Ar ambiente", .enclosure)
        case ("Th", "H"): return ("Dissipador", .enclosure)
        case ("Ts", "P"): return ("Apoio das mãos", .enclosure)
        case ("Tp", "P"), ("Tp", "C"): return ("Fonte de alimentação", .power)
        default: return nil
        }
    }

    private static func event(_ name: String) -> (String, SensorPart)? {
        if name.hasPrefix("pACC MTR") || name.hasPrefix("eACC MTR") { return ("Processador", .cpu) }
        if name.hasPrefix("GPU MTR") { return ("Gráficos", .gpu) }
        if name.hasPrefix("ANE MTR") { return ("Motor neural", .chip) }
        if name.hasPrefix("ISP MTR") { return ("Processador de imagem", .chip) }
        if name.hasPrefix("SOC MTR") || name.hasPrefix("PMGR SOC") { return ("Chip", .chip) }
        if name.hasPrefix("NAND") { return ("Memória flash", .storage) }
        if name.hasPrefix("gas gauge battery") { return ("Bateria", .battery) }
        // The calibration channel, "PMU tcal", is a constant and stays out.
        if name.hasPrefix("PMU") && name.contains("tdie") { return ("Chip", .chip) }
        if name.hasPrefix("PMU") && name.contains("tdev") { return ("Placa", .power) }
        return nil
    }
}

/// What was seen since the app opened: a curve for each part and the extremes of each sensor.
public struct HeatLog: Sendable {
    public struct Point: Sendable, Identifiable {
        public let id: Date
        /// Hottest sensor of each part.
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
        let values = Dictionary(sensors.map { ($0.label.part, $0.celsius) }, uniquingKeysWith: max)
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
