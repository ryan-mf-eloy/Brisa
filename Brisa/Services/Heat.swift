import BrisaCore
import Foundation
import IOKit
import Observation

struct HeatReading: Identifiable, Sendable {
    let id: Date
    let sensors: [Sensor]
    let fans: [Fan]
    let state: HeatState
    /// Speed the processor may reach now, in percent, when macOS says it.
    let speedLimit: Int?
    /// Temperature values without a known meaning. They are counted, never shown as if they had a name.
    let unknown: Int
    var sample = false
    func hottest(_ part: SensorPart) -> Double? {
        sensors.filter { $0.label.part == part }.map(\.celsius).max()
    }
    func average(_ part: SensorPart) -> Double? {
        let values = sensors.filter { $0.label.part == part }.map(\.celsius)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    var parts: [SensorPart] { Set(sensors.map(\.label.part)).sorted() }
}

protocol HeatProviding: Sendable {
    func read() async -> HeatReading
}

/// Reads the controller and the temperature events of the Mac. Nothing is written, not even the speed of the fans.
actor HeatProbe: HeatProviding {
    private final class Source {
        let controller = br_controller_open()
        let events = br_heat_open()
        deinit {
            br_controller_close(controller)
            br_heat_close(events)
        }
    }
    private var source: Source?
    private var temperatures = [String]()
    private var fanCount = 0
    private var labels = [SensorLabel]()
    private var names = [String]()

    func read() -> HeatReading {
        let source = source ?? open()
        var values = [String: Double]()
        let events = self.events(source)
        let current = events.map(\.0)
        if current != names || labels.isEmpty {
            names = current
            labels = SensorCatalog.labels(
                controller: temperatures, events: current, appleSilicon: Self.appleSilicon, chip: Self.chip)
        }
        var copies = [String: Int]()
        for (name, celsius) in events {
            copies[name, default: 0] += 1
            values["hid:" + name + (copies[name]! > 1 ? "#\(copies[name]!)" : "")] = celsius
        }
        for label in labels where label.source == .smc { values[label.id] = value(label.key, source) }
        let fans = (0..<fanCount).compactMap { id in
            Fan(
                id: id, rpm: value("F\(id)Ac", source), slowest: value("F\(id)Mn", source),
                fastest: value("F\(id)Mx", source))
        }
        let limit = br_speed_limit()
        return HeatReading(
            id: Date(), sensors: SensorCatalog.sensors(labels, values: values), fans: fans,
            state: HeatState(rawValue: ProcessInfo.processInfo.thermalState.rawValue) ?? .nominal,
            speedLimit: limit >= 0 ? Int(limit) : nil,
            unknown: temperatures.count + names.count - labels.count)
    }

    /// The list of keys does not change while the Mac is on, so it is read once.
    private func open() -> Source {
        let new = Source()
        source = new
        var key = [CChar](repeating: 0, count: 5)
        for index in 0..<br_controller_count(new.controller) {
            guard br_controller_key(new.controller, index, &key) != 0, key[0] == 0x54 else { continue }
            let name = Self.text(key)
            // Values that never look like a temperature are settings of the controller.
            if value(name, new) != nil { temperatures.append(name) }
        }
        fanCount = min(9, max(0, Int(value("FNum", new) ?? 0)))
        return new
    }

    private func value(_ key: String, _ source: Source) -> Double? {
        var sample = ControllerSample()
        guard br_controller_read(source.controller, key, &sample) != 0 else { return nil }
        let type = withUnsafeBytes(of: sample.type) { Self.text($0.map { CChar(bitPattern: $0) }) }
        let bytes = withUnsafeBytes(of: sample.bytes) { Array($0.prefix(Int(sample.size))) }
        return ControllerValue.decode(type: type, bytes: bytes)
    }

    private func events(_ source: Source) -> [(String, Double)] {
        guard let client = source.events else { return [] }
        var samples = [HeatSample](repeating: HeatSample(), count: 128)
        let count = Int(br_heat_read(client, &samples, 128))
        return samples.prefix(count).map { sample in
            (withUnsafeBytes(of: sample.name) { Self.text($0.map { CChar(bitPattern: $0) }) }, sample.celsius)
        }.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    private static func text(_ characters: [CChar]) -> String {
        String(decoding: characters.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static let chip: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var name = [CChar](repeating: 0, count: size)
        return sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 ? text(name) : ""
    }()
    private static let appleSilicon: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }()
}

@MainActor @Observable
final class HeatMonitor {
    private let probe: any HeatProviding
    private var sampling = false
    private(set) var reading: HeatReading?
    private(set) var log = HeatLog()

    init(probe: (any HeatProviding)? = nil) {
        #if DEBUG
            self.probe = probe ?? SampleHeat.requested ?? HeatProbe()
        #else
            self.probe = probe ?? HeatProbe()
        #endif
    }

    /// Temperatures follow the window, like every other reading: nothing is collected while it is hidden.
    func run(while visible: Bool) async {
        while visible && !Task.isCancelled {
            await update()
            try? await Task.sleep(for: .seconds(3))
        }
    }

    func update() async {
        guard !sampling else { return }
        sampling = true
        defer { sampling = false }
        let next = await probe.read()
        reading = next
        log.add(next.sensors, fans: next.fans, at: next.id)
    }

    func resetExtremes() {
        guard let reading else { return }
        log.resetExtremes(reading.sensors, fans: reading.fans, at: Date())
    }

    /// The part that best answers "is my Mac hot?".
    var main: SensorPart? {
        guard let parts = reading?.parts else { return nil }
        return [.cpu, .chip, .gpu].first(where: parts.contains) ?? parts.first
    }
}

#if DEBUG
    /// Invented values for the interface tests, because the Apple Silicon virtual machine has no sensors and no machine
    /// overheats on request. Only Debug builds have this code, it needs a variable set by the test, and the screen says
    /// that the data is for testing.
    struct SampleHeat: HeatProviding {
        let hot: Bool
        static var requested: (any HeatProviding)? {
            ProcessInfo.processInfo.environment["BRISA_TEST_SENSORS"].map { SampleHeat(hot: $0 == "quente") }
        }
        func read() async -> HeatReading {
            let labels = SensorCatalog.labels(
                controller: ["Tp01", "Tp05", "Tp09", "Tp0D", "Tg0f", "Tg0j", "Tm02", "TB0T", "TW0P", "Ts0P"],
                events: ["NAND CH0 temp", "PMU tdie1", "PMU tdev1"], appleSilicon: true)
            let now = Date()
            let wave = sin(now.timeIntervalSinceReferenceDate / 5)
            let base: [SensorPart: Double] = [
                .cpu: 56, .gpu: 48, .chip: 52, .memory: 45, .storage: 38, .battery: 31, .power: 40, .wireless: 41,
                .enclosure: 30,
            ]
            var values = [String: Double]()
            for (index, label) in labels.enumerated() {
                let heat = label.part <= .chip ? wave * 4 + (hot ? 34 : 0) : wave * 0.6
                values[label.id] = (base[label.part] ?? 30) + Double(index % 4) * 2 + heat
            }
            return HeatReading(
                id: now, sensors: SensorCatalog.sensors(labels, values: values),
                fans: [Fan(id: 0, rpm: hot ? 5400 : 1850 + wave * 90, limits: 1200...5900)],
                state: hot ? .serious : .nominal, speedLimit: hot ? 80 : nil, unknown: 24, sample: true)
        }
    }
#endif
