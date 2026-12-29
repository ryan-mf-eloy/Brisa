import BrisaCore
import XCTest

final class SensorTests: XCTestCase {
    func testDecodesTheTypesOfTheController() {
        XCTAssertEqual(ControllerValue.decode(type: "sp78", bytes: [0x3C, 0x80]), 60.5)
        XCTAssertEqual(ControllerValue.decode(type: "sp78", bytes: [0x81, 0x00]), -127)
        XCTAssertEqual(ControllerValue.decode(type: "fpe2", bytes: [0x1C, 0x20]), 1800)
        XCTAssertEqual(ControllerValue.decode(type: "flt ", bytes: [0x00, 0x00, 0x72, 0x42]), 60.5)
        XCTAssertEqual(ControllerValue.decode(type: "ui8 ", bytes: [2]), 2)
        XCTAssertEqual(ControllerValue.decode(type: "ui16", bytes: [1, 0]), 256)
        XCTAssertEqual(ControllerValue.decode(type: "ui32", bytes: [0, 0, 1, 2]), 258)
        XCTAssertEqual(ControllerValue.decode(type: "ioft", bytes: [0, 0x80, 0x2A, 0, 0, 0, 0, 0]), 42.5)
    }

    func testRejectsWhatItDoesNotUnderstand() {
        XCTAssertNil(ControllerValue.decode(type: "flt ", bytes: [0x00, 0x00, 0xC0, 0x7F]), "NaN")
        XCTAssertNil(ControllerValue.decode(type: "flt ", bytes: [1, 2]))
        XCTAssertNil(ControllerValue.decode(type: "sp78", bytes: [1]))
        XCTAssertNil(ControllerValue.decode(type: "sp77", bytes: [1, 2]))
        XCTAssertNil(ControllerValue.decode(type: "ch8*", bytes: [1, 2, 3, 4]))
        XCTAssertNil(ControllerValue.decode(type: "", bytes: []))
    }

    /// The same letters mean different things: "Tp" is the processor on Apple Silicon and the power supply on Intel.
    func testKeysDependOnTheArchitecture() {
        func part(_ key: String, _ silicon: Bool) -> SensorPart? {
            SensorCatalog.labels(controller: [key], events: [], appleSilicon: silicon).first?.part
        }
        XCTAssertEqual(part("Tp0P", true), .cpu)
        XCTAssertEqual(part("Tp0P", false), .power)
        XCTAssertEqual(part("Ts0P", true), .enclosure)
        XCTAssertEqual(part("Tg0f", true), .gpu)
        XCTAssertEqual(part("TG0D", false), .gpu)
        XCTAssertEqual(part("TC3C", false), .cpu)
        XCTAssertEqual(part("TH0x", true), .storage)
        XCTAssertNil(part("TVD0", true))
        // Only the M3 family is known to use "Tf" for the cores. Elsewhere it is just a point of the chip.
        func third(_ key: String, _ chip: String) -> SensorPart? {
            SensorCatalog.labels(controller: [key], events: [], appleSilicon: true, chip: chip).first?.part
        }
        XCTAssertEqual(third("Tf04", "Apple M3 Pro"), .cpu)
        XCTAssertEqual(third("Tf4A", "Apple M3 Max"), .cpu)
        XCTAssertEqual(third("Tf14", "Apple M3"), .gpu)
        XCTAssertEqual(third("Tf34", "Apple M3 Ultra"), .chip)
        XCTAssertEqual(third("Tf04", "Apple M4"), .chip)
        XCTAssertNil(part("TC0P", true))
    }

    func testNamesAreNumberedAndIdentifiersUnique() {
        let labels = SensorCatalog.labels(
            controller: ["TC2C", "TC1C", "TC0P", "TC0p", "TB0T"],
            events: ["gas gauge battery", "gas gauge battery", "PMU tcal", "PMU tdie1"], appleSilicon: false)
        XCTAssertEqual(labels.filter { $0.key.hasSuffix("C") }.map(\.name), ["Core 1", "Core 2"])
        XCTAssertEqual(labels.first { $0.key == "TC0P" }?.name, "Processor proximity")
        XCTAssertFalse(labels.contains { $0.key == "TC0p" || $0.key == "PMU tcal" })
        XCTAssertEqual(labels.filter { $0.source == .hid && $0.part == .battery }.map(\.name), ["Battery 1", "Battery 2"])
        XCTAssertEqual(Set(labels.map(\.id)).count, labels.count)
    }

    func testControllerWinsAndImpossibleValuesDisappear() {
        let labels = SensorCatalog.labels(
            controller: ["Tp01", "Tp05", "Tp09"], events: ["pACC MTR Temp Sensor0", "gas gauge battery", "PMU tdie1"],
            appleSilicon: true)
        func read(_ values: [String: Double]) -> [String: Double] {
            Dictionary(
                SensorCatalog.sensors(labels, values: values).map { ($0.label.key, $0.celsius) },
                uniquingKeysWith: { a, _ in a })
        }
        let all = [
            "smc:Tp01": 61.5, "smc:Tp05": 4.0, "smc:Tp09": 129.0, "hid:pACC MTR Temp Sensor0": 58.0,
            "hid:gas gauge battery": 31.0, "hid:PMU tdie1": -3.0,
        ]
        XCTAssertEqual(read(all), ["Tp01": 61.5, "gas gauge battery": 31])
        // Without a valid value in the controller, the other source takes its place.
        XCTAssertEqual(
            read(["smc:Tp01": 0, "hid:pACC MTR Temp Sensor0": 58]), ["pACC MTR Temp Sensor0": 58])
        XCTAssertEqual(read([:]), [:])
        XCTAssertEqual(read(["smc:Tp01": .nan]), [:])
    }

    func testFansKeepOnlyPossibleValues() {
        XCTAssertEqual(Fan(id: 0, rpm: 1800, slowest: 1200, fastest: 5900)?.limits, 1200...5900)
        XCTAssertEqual(Fan(id: 1, rpm: 0, slowest: nil, fastest: nil)?.name, "Fan 2")
        XCTAssertNil(Fan(id: 0, rpm: 1800, slowest: 5900, fastest: 1200)?.limits)
        XCTAssertNil(Fan(id: 0, rpm: nil, slowest: 1200, fastest: 5900))
        XCTAssertNil(Fan(id: 0, rpm: 65_535, slowest: 1200, fastest: 5900))
    }

    func testLogKeepsTheHottestAndTheExtremes() throws {
        let labels = SensorCatalog.labels(controller: ["Tp01", "Tp05"], events: [], appleSilicon: true)
        func sensors(_ a: Double, _ b: Double) -> [Sensor] {
            SensorCatalog.sensors(labels, values: ["smc:Tp01": a, "smc:Tp05": b])
        }
        let start = Date(timeIntervalSince1970: 1_000)
        var log = HeatLog()
        let fan = [Fan(id: 0, rpm: 1500, limits: nil)]
        log.add(sensors(50, 60), fans: fan, at: start)
        log.add(sensors(70, 55), fans: [], at: start + 3)
        XCTAssertEqual(log.points.map { $0.values[.cpu] }, [55, 62.5])
        XCTAssertEqual(log.extremes["smc:Tp01"], 50...70)
        XCTAssertEqual(log.extremes["fan:0"], 1500...1500)
        // A pause may not become a straight line between two distant readings.
        log.add(sensors(40, 41), fans: [], at: start + 60)
        XCTAssertEqual(log.points.count, 1)
        XCTAssertEqual(log.extremes["smc:Tp01"], 40...70)
        XCTAssertEqual(log.since, start)
        for step in 1...300 { log.add(sensors(40, 41), fans: [], at: start + 60 + Double(step) * 3) }
        XCTAssertEqual(log.points.count, 201)
        log.resetExtremes(sensors(45, 46), fans: [], at: start + 2_000)
        XCTAssertEqual(log.extremes, ["smc:Tp01": 45...45, "smc:Tp05": 46...46])
        XCTAssertEqual(log.since, start + 2_000)
    }

    /// One hot point may not speak for the whole processor, and what is around the cores may not hide them.
    func testOneNumberForEachPart() {
        func sensors(_ keys: [String: Double], silicon: Bool) -> [Sensor] {
            let labels = SensorCatalog.labels(controller: keys.keys.sorted(), events: [], appleSilicon: silicon)
            return SensorCatalog.sensors(labels, values: Dictionary(uniqueKeysWithValues: keys.map { ("smc:" + $0, $1) }))
        }
        let chip = sensors(["Tp01": 102, "Tp05": 78, "Tp09": 72, "TB0T": 30, "TB1T": 33], silicon: true)
        XCTAssertEqual(chip.typical(.cpu), 84)
        XCTAssertEqual(chip.hottest(.cpu), 102)
        XCTAssertEqual(chip.typical(.battery), 33)
        XCTAssertNil(chip.typical(.gpu))
        let intel = sensors(["TC1C": 90, "TC2C": 80, "TC0P": 40, "TC0F": 95], silicon: false)
        XCTAssertEqual(intel.typical(.cpu), 85)
        XCTAssertEqual(intel.hottest(.cpu), 95)
    }
}
