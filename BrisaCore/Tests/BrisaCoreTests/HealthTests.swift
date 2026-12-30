import Foundation
import XCTest

@testable import BrisaCore

/// Samples in the exact formats of macOS. The ones of the virtual Macs are what these machines print. The ones of
/// laptops and of worn disks follow outputs published by their owners, with other numbers of series.
final class HealthTests: XCTestCase {
    // MARK: Samples

    private func plist(_ body: String) -> Data {
        Data(
            ("<?xml version=\"1.0\" encoding=\"UTF-8\"?><!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
                + "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\"><plist version=\"1.0\">" + body + "</plist>").utf8)
    }
    private func dictionary(_ body: String) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: plist(body), format: nil) as? [String: Any])
    }
    private func numbers(_ values: [(String, Int)]) -> String {
        values.map { "<key>\($0.0)</key><integer>\($0.1)</integer>" }.joined()
    }

    private func report(health: String = "Good", capacity: String? = "84%", cycles: Int = 224) -> Data {
        let share = capacity.map { ",\n        \"sppower_battery_health_maximum_capacity\" : \"\($0)\"" } ?? ""
        return Data(
            """
            {
              "SPPowerDataType" : [
                {
                  "_name" : "spbattery_information",
                  "sppower_battery_charge_info" : {
                    "sppower_battery_at_warn_level" : "FALSE",
                    "sppower_battery_fully_charged" : "FALSE",
                    "sppower_battery_is_charging" : "TRUE",
                    "sppower_battery_state_of_charge" : 76
                  },
                  "sppower_battery_health_info" : {
                    "sppower_battery_cycle_count" : \(cycles),
                    "sppower_battery_health" : "\(health)"\(share)
                  },
                  "sppower_battery_model_info" : {
                    "sppower_battery_device_name" : "bq40z651",
                    "sppower_battery_serial_number" : "F8Y0000000000000"
                  }
                },
                {
                  "_name" : "sppower_information",
                  "AC Power" : { "Current Power Source" : "TRUE", "System Sleep Timer" : 1 }
                },
                { "_name" : "sppower_hwconfig_information", "sppower_ups_installed" : "FALSE" },
                {
                  "_name" : "sppower_ac_charger_information",
                  "sppower_ac_charger_watts" : "67",
                  "sppower_battery_charger_connected" : "TRUE",
                  "sppower_battery_is_charging" : "TRUE"
                }
              ]
            }
            """.utf8)
    }

    /// The Mac mini of the validation, without a battery.
    private let desktop = Data(
        """
        { "SPPowerDataType" : [
          { "_name" : "sppower_information", "AC Power" : { "Current Power Source" : "TRUE", "Hibernate Mode" : 0 } },
          { "_name" : "sppower_hwconfig_information", "sppower_ups_installed" : "FALSE" } ] }
        """.utf8)

    private let power: [String: Any] = [
        "Battery Provides Time Remaining": 1, "Current Capacity": 76, "Max Capacity": 100, "DesignCycleCount": 1000,
        "Is Charging": true, "Name": "InternalBattery-0", "Power Source State": "AC Power", "Time to Empty": 0,
        "Time to Full Charge": 72, "Type": "InternalBattery",
    ]

    /// `ioreg -a -r -l -c AppleSmartBattery` up to macOS 26 on Apple Silicon.
    private func silicon() throws -> [String: Any] {
        try dictionary(
            "<dict>" + numbers([
                ("AppleRawCurrentCapacity", 3650), ("AppleRawMaxCapacity", 4800), ("CurrentCapacity", 76), ("CycleCount", 224),
                ("DesignCapacity", 6075), ("DesignCycleCount9C", 1000), ("MaxCapacity", 100), ("PermanentFailureStatus", 0),
                ("Temperature", 3088), ("NominalChargeCapacity", 5011),
            ])
                + "<key>AdapterDetails</key><dict><key>Watts</key><integer>67</integer><key>Name</key><string>67W USB-C Power Adapter</string></dict>"
                + "<key>BatteryData</key><dict>" + numbers([("FccComp1", 5103), ("ManufactureDate", 57_390_245_359_923), ("CycleCount", 224)]) + "</dict>"
                + "<key>BatteryInstalled</key><true/><key>ExternalConnected</key><true/><key>IsCharging</key><true/></dict>")
    }

    /// Since macOS 27 most keys are one level down, and some are in the pack.
    private func moved() throws -> [String: Any] {
        try dictionary(
            "<dict>" + numbers([("CurrentCapacity", 80), ("CycleCount", 561), ("DesignCycleCount9C", 1000), ("MaxCapacity", 100)])
                + "<key>BatteryData</key><dict>"
                + numbers([("AppleRawMaxCapacity", 6804), ("DesignCapacity", 8694), ("FullChargeCapacity", 6804), ("MaxCapacity", 100), ("NominalChargeCapacity", 7048)])
                + "</dict><key>IORegistryEntryChildren</key><array><dict><key>IOObjectClass</key><string>AppleSmartBatteryPack</string>"
                + "<key>BatteryData</key><dict>" + numbers([("Temperature", 3750), ("PermanentFailureStatus", 0)]) + "</dict></dict></array></dict>")
    }

    private func intel() throws -> [String: Any] {
        // 14 March 2019: (2019 − 1980) × 512 + 3 × 32 + 14.
        try dictionary(
            "<dict>" + numbers([
                ("CurrentCapacity", 5214), ("CycleCount", 412), ("DesignCapacity", 7336), ("DesignCycleCount9C", 1000),
                ("ManufactureDate", 20078), ("MaxCapacity", 6381), ("Temperature", 3041), ("PermanentFailureStatus", 0),
            ]) + "<key>BatteryInstalled</key><true/><key>ExternalConnected</key><false/><key>IsCharging</key><false/></dict>")
    }

    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    // MARK: Battery

    func testAppleSiliconAgreesWithSystemSettings() throws {
        let battery = try XCTUnwrap(
            Battery.read(report: report(), registry: silicon(), power: power, adapter: ["Watts": 67], appleSilicon: true, now: now))
        XCTAssertEqual(battery.capacity, 84, "The number of macOS, not 4800 ÷ 6075")
        XCTAssertTrue(battery.official)
        XCTAssertEqual(battery.full, 4800, "MaxCapacity is a percentage here")
        XCTAssertEqual(battery.design, 6075)
        XCTAssertEqual(battery.cycles, 224)
        XCTAssertEqual(battery.limit, 1000)
        XCTAssertEqual(battery.condition, .normal)
        XCTAssertEqual(battery.charge, 76)
        XCTAssertEqual(battery.flow, .charging)
        XCTAssertEqual(battery.minutes, 72)
        XCTAssertEqual(battery.watts, 67)
        XCTAssertEqual(try XCTUnwrap(battery.celsius), 30.88, accuracy: 0.001)
        XCTAssertEqual(battery.made, date(2023, 5, 24))
        XCTAssertEqual(battery.judgement.verdict, .good)
    }

    func testKeysThatMovedInNewerVersionsAreFound() throws {
        let battery = try XCTUnwrap(
            Battery.read(report: report(capacity: "80%", cycles: 561), registry: moved(), power: nil, sensor: 31.5, appleSilicon: true, now: now))
        XCTAssertEqual(battery.full, 6804)
        XCTAssertEqual(battery.design, 8694)
        XCTAssertEqual(battery.celsius, 31.5, "The sensor of the controller comes first")
        XCTAssertNil(battery.made)
        let alone = try XCTUnwrap(Battery.read(report: nil, registry: moved(), power: nil, appleSilicon: true, now: now))
        XCTAssertEqual(alone.capacity, 81)
        XCTAssertFalse(alone.official, "Worked out, and the screen says so")
        XCTAssertEqual(alone.celsius, 37.5)
        XCTAssertEqual(alone.cycles, 561)
        XCTAssertNil(alone.condition)
        XCTAssertEqual(alone.judgement.verdict, .good)
    }

    func testIntelCountsInMilliampereHours() throws {
        let source: [String: Any] = [
            "Current Capacity": 82, "Max Capacity": 100, "Is Charging": false, "Power Source State": "Battery Power",
            "Time to Empty": 254, "BatteryHealth": "Good",
        ]
        let battery = try XCTUnwrap(Battery.read(report: nil, registry: intel(), power: source, appleSilicon: false, now: now))
        XCTAssertEqual(battery.capacity, 87)
        XCTAssertFalse(battery.official)
        XCTAssertEqual(battery.full, 6381)
        XCTAssertEqual(battery.made, date(2019, 3, 14))
        XCTAssertEqual(battery.flow, .draining)
        XCTAssertEqual(battery.minutes, 254)
        XCTAssertNil(battery.watts)
        XCTAssertNil(battery.celsius, "The unit is not certain on Intel, so only the sensor counts")
        XCTAssertEqual(battery.condition, .normal)
    }

    func testAMacWithoutBattery() {
        XCTAssertNil(Battery.read(report: desktop, registry: nil, power: nil, appleSilicon: false))
        XCTAssertNil(Battery.read(report: nil, registry: ["BatteryInstalled": false, "MaxCapacity": 0], power: nil, appleSilicon: false))
        XCTAssertNil(Battery.read(report: Data("not json".utf8), registry: nil, power: nil, appleSilicon: true))
    }

    /// The newest laptops hide the registry from other apps, and the report is all there is.
    func testTheReportIsEnough() throws {
        let battery = try XCTUnwrap(Battery.read(report: report(), registry: nil, power: nil, appleSilicon: true))
        XCTAssertEqual(battery.capacity, 84)
        XCTAssertEqual(battery.charge, 76)
        XCTAssertEqual(battery.watts, 67)
        XCTAssertTrue(battery.plugged)
        XCTAssertNil(battery.limit)
        XCTAssertNil(battery.celsius)
    }

    func testConditionAndWearOfTheBattery() throws {
        func judged(_ health: String, _ capacity: String?, _ cycles: Int = 100) throws -> Judgement {
            try XCTUnwrap(
                Battery.read(report: report(health: health, capacity: capacity, cycles: cycles), registry: nil, power: power, appleSilicon: true)
            ).judgement
        }
        for word in ["Fair", "Poor", "Check Battery"] {
            let judgement = try judged(word, "91%")
            XCTAssertEqual(judgement.verdict, .act)
            XCTAssertTrue(judgement.alerts)
            XCTAssertNotNil(judgement.step)
        }
        XCTAssertEqual(try judged("Good", "80%").verdict, .good)
        XCTAssertEqual(try judged("Good", "79%").verdict, .watch)
        XCTAssertFalse(try judged("Good", "79%").alerts, "Wear is normal and does not interrupt")
        XCTAssertEqual(try judged("Good", "95%", 1000).verdict, .watch)
        XCTAssertNil(try judged("Curious", "95%").verdict, "A word that is not known decides nothing")
        XCTAssertEqual(try judged("Curious", "95%").reason, "macOS says: Curious.")
        XCTAssertNil(Battery().judgement.verdict)
    }

    func testFlowOfTheCharge() throws {
        func flow(_ changes: [String: Any]) -> Battery.Flow? {
            Battery.read(report: nil, registry: nil, power: power.merging(changes) { $1 }, appleSilicon: true)?.flow
        }
        XCTAssertEqual(flow([:]), .charging)
        XCTAssertEqual(flow(["Is Charging": false]), .held, "As with the limit of 80%")
        XCTAssertEqual(flow(["Is Charging": false, "Is Charged": true]), .full)
        XCTAssertEqual(flow(["Is Charging": false, "Power Source State": "Battery Power"]), .draining)
        let waiting = Battery.read(report: nil, registry: nil, power: power.merging(["Time to Full Charge": -1]) { $1 }, appleSilicon: true)
        XCTAssertNil(try XCTUnwrap(waiting).minutes)
    }

    func testDatesOfManufacture() {
        XCTAssertEqual(Battery.made(20078, now: now), date(2019, 3, 14))
        XCTAssertNil(Battery.made(5, now: now), "January 1980")
        // "900618" would be the year 2082. That battery has no date in macOS either.
        XCTAssertNil(Battery.made(ascii("900618"), now: now))
        XCTAssertEqual(Battery.made(ascii("320318"), now: now), date(2024, 3, 18))
        XCTAssertNil(Battery.made(ascii("329918"), now: now))
        XCTAssertNil(Battery.made(ascii("3x0318"), now: now))
    }
    private func ascii(_ text: String) -> Int { text.utf8.reversed().reduce(0) { $0 << 8 | Int($1) } }
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    // MARK: Disks

    private func info(
        _ id: String = "disk0", model: String, bus: String, inside: Bool = true, solid: Bool? = true, smart: String,
        size: Int = 994_662_584_320, place: String = "Physical", log: String = "<dict/>"
    ) -> Data {
        let state = solid.map { "<key>SolidState</key><\($0)/>" } ?? ""
        return plist(
            "<dict><key>BusProtocol</key><string>\(bus)</string><key>DeviceIdentifier</key><string>\(id)</string>"
                + "<key>Internal</key><\(inside)/><key>IORegistryEntryName</key><string>\(model) Media</string>"
                + "<key>MediaName</key><string>\(model)</string><key>SMARTDeviceSpecificKeysMayVaryNotGuaranteed</key>\(log)"
                + "<key>SMARTStatus</key><string>\(smart)</string><key>Size</key><integer>\(size)</integer>\(state)"
                + "<key>TotalSize</key><integer>\(size)</integer><key>VirtualOrPhysical</key><string>\(place)</string><key>WholeDisk</key><true/></dict>")
    }
    private func log(_ changes: [String: Int] = [:]) -> String {
        var values = [
            "AVAILABLE_SPARE": 100, "AVAILABLE_SPARE_THRESHOLD": 99, "CONTROLLER_BUSY_TIME_0": 0, "CONTROLLER_BUSY_TIME_1": 0,
            "DATA_UNITS_READ_0": 24_701_683, "DATA_UNITS_READ_1": 0, "DATA_UNITS_WRITTEN_0": 10_210_819, "DATA_UNITS_WRITTEN_1": 0,
            "HOST_READ_COMMANDS_0": 470_220_191, "HOST_READ_COMMANDS_1": 0, "MEDIA_ERRORS_0": 0, "MEDIA_ERRORS_1": 0,
            "NUM_ERROR_INFO_LOG_ENTRIES_0": 0, "PERCENTAGE_USED": 0, "POWER_CYCLES_0": 228, "POWER_CYCLES_1": 0,
            "POWER_ON_HOURS_0": 254, "POWER_ON_HOURS_1": 0, "TEMPERATURE": 302, "UNSAFE_SHUTDOWNS_0": 17, "UNSAFE_SHUTDOWNS_1": 0,
        ]
        values.merge(changes) { $1 }
        return "<dict>" + numbers(values.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }) + "</dict>"
    }

    func testTheDiskOfAnAppleSiliconMac() throws {
        let drive = try XCTUnwrap(
            Drive.read(info: info(model: "APPLE SSD AP1024Z", bus: "Apple Fabric", smart: "Verified", log: log())))
        XCTAssertEqual(drive.model, "APPLE SSD AP1024Z")
        XCTAssertEqual(drive.kind, .ssd)
        XCTAssertTrue(drive.inside)
        XCTAssertEqual(drive.smart, .verified)
        XCTAssertEqual(drive.life, 100)
        XCTAssertEqual(drive.spare, 100)
        XCTAssertEqual(drive.written, 5_227_939_328_000)
        XCTAssertEqual(drive.read, 12_647_261_696_000)
        XCTAssertEqual(drive.hours, 254)
        XCTAssertEqual(drive.starts, 228)
        XCTAssertEqual(drive.cuts, 17)
        XCTAssertEqual(drive.errors, 0)
        XCTAssertEqual(try XCTUnwrap(drive.celsius), 28.85, accuracy: 0.001)
        XCTAssertEqual(drive.judgement, Judgement(.good, "The disk reports no problem."))
    }

    /// The two machines of the validation, exactly as they answer.
    func testVirtualDisksReportNothing() throws {
        let intel = try XCTUnwrap(Drive.read(info: info(model: "VEERTU ANKA", bus: "SATA", solid: false, smart: "Not Supported")))
        XCTAssertEqual(intel.kind, .hard)
        XCTAssertNil(intel.judgement.verdict)
        XCTAssertNotNil(intel.judgement.step)
        XCTAssertFalse(intel.speaks)
        let silicon = try XCTUnwrap(
            Drive.read(info: info(model: "Apple Inc. VirtIO Block Media", bus: "", smart: "Not Supported", place: "Unknown")))
        XCTAssertEqual(silicon.model, "Apple Inc. VirtIO Block")
        XCTAssertEqual(silicon.kind, .ssd)
        XCTAssertNil(silicon.judgement.verdict)
        XCTAssertNil(Drive.read(info: info("disk2", model: "Disk Image", bus: "Disk Image", smart: "Not Supported", place: "Virtual")))
        XCTAssertNil(Drive.read(info: info("disk4", model: "Card Reader", bus: "USB", smart: "Not Supported", size: 0)))
        XCTAssertNil(Drive.read(info: Data("disk9 not found".utf8)))
    }

    func testAnUSBDiskIsNotJudged() throws {
        let drive = try XCTUnwrap(
            Drive.read(info: info("disk5", model: "Elements 25A3", bus: "USB", inside: false, solid: nil, smart: "Not Supported")))
        XCTAssertEqual(drive.kind, .unknown)
        XCTAssertNil(drive.life)
        XCTAssertNil(drive.judgement.verdict)
        XCTAssertTrue(drive.judgement.reason.contains("USB"))
        // An adapter that answers with an empty page does not make a dead disk.
        let zeros = Dictionary(uniqueKeysWithValues: ["AVAILABLE_SPARE", "TEMPERATURE", "POWER_ON_HOURS_0", "DATA_UNITS_WRITTEN_0"].map { ($0, 0) })
        let empty = try XCTUnwrap(
            Drive.read(info: info("disk5", model: "Case", bus: "USB", inside: false, smart: "Not Supported", log: log(zeros))))
        XCTAssertNil(empty.spare)
        XCTAssertNil(empty.judgement.verdict)
    }

    func testVerdictsOfTheDisks() throws {
        func judged(_ smart: String = "Verified", _ changes: [String: Int] = [:]) throws -> Judgement {
            try XCTUnwrap(Drive.read(info: info(model: "SSD", bus: "PCI-Express", inside: false, smart: smart, log: log(changes)))).judgement
        }
        XCTAssertEqual(try judged("Failing").verdict, .act)
        XCTAssertTrue(try judged("Failing").alerts)
        XCTAssertEqual(try judged("Verified", ["PERCENTAGE_USED": 79]).verdict, .good)
        XCTAssertEqual(try judged("Verified", ["PERCENTAGE_USED": 92]).verdict, .watch)
        XCTAssertTrue(try judged("Verified", ["PERCENTAGE_USED": 92]).alerts)
        XCTAssertEqual(try judged("Verified", ["PERCENTAGE_USED": 118]).verdict, .act)
        XCTAssertEqual(try judged("Verified", ["AVAILABLE_SPARE": 98]).verdict, .watch)
        XCTAssertFalse(try judged("Verified", ["AVAILABLE_SPARE": 98]).alerts)
        XCTAssertEqual(try judged("Verified", ["AVAILABLE_SPARE": 6, "AVAILABLE_SPARE_THRESHOLD": 10]).verdict, .act)
        XCTAssertEqual(try judged("Verified", ["MEDIA_ERRORS_0": 1]).reason, "It counted 1 error that it could not correct.")
        XCTAssertEqual(try judged("Verified", ["MEDIA_ERRORS_0": 3, "PERCENTAGE_USED": 101]).verdict, .act, "The most serious one speaks")
        XCTAssertEqual(try judged("Not Supported").verdict, .good, "The log is enough")
    }

    func testVolumesOfEachDisk() throws {
        func volume(_ id: String, _ name: String, _ place: String?) -> String {
            "<dict><key>DeviceIdentifier</key><string>\(id)</string><key>VolumeName</key><string>\(name)</string>"
                + (place.map { "<key>MountPoint</key><string>\($0)</string>" } ?? "") + "</dict>"
        }
        func part(_ id: String, _ mark: String) -> String {
            "<dict><key>DeviceIdentifier</key><string>\(id)</string><key>DiskUUID</key><string>\(mark)</string></dict>"
        }
        let list = plist(
            "<dict><key>AllDisksAndPartitions</key><array>"
                + "<dict><key>DeviceIdentifier</key><string>disk0</string><key>Partitions</key><array>" + part("disk0s1", "A") + part("disk0s2", "B") + "</array></dict>"
                + "<dict><key>DeviceIdentifier</key><string>disk2</string><key>APFSPhysicalStores</key><array><dict><key>DeviceIdentifier</key><string>disk0s2</string></dict></array>"
                + "<key>APFSVolumes</key><array>" + volume("disk2s5", "Data", "/System/Volumes/Data") + volume("disk2s7", "Projects", "/Volumes/Projects")
                + volume("disk2s1", "Macintosh HD", nil) + volume("disk2s1s1", "Macintosh HD", "/") + volume("disk2s2", "Preboot", "/System/Volumes/Preboot") + "</array></dict>"
                + "<dict><key>DeviceIdentifier</key><string>disk5</string><key>MountPoint</key><string>/Volumes/CAMERA</string><key>VolumeName</key><string>CAMERA</string></dict>"
                + "<dict><key>DeviceIdentifier</key><string>disk6</string><key>Partitions</key><array>" + volume("disk6s1", "EFI", nil) + volume("disk6s2", "Backup", "/Volumes/Backup") + "</array></dict>"
                + "</array><key>WholeDisks</key><array><string>disk0</string><string>disk5</string><string>disk6</string><string>../x</string></array></dict>")
        XCTAssertEqual(Drive.identifiers(list), ["disk0", "disk5", "disk6"])
        func names(_ id: String) throws -> [String] {
            try XCTUnwrap(Drive.read(info: info(id, model: "Disk", bus: "USB", smart: "Not Supported"), list: list)).volumes
        }
        XCTAssertEqual(try names("disk0"), ["Macintosh HD", "Projects"], "The parts of macOS are not volumes for a person")
        XCTAssertEqual(try names("disk5"), ["CAMERA"])
        XCTAssertEqual(try names("disk6"), ["Backup"])
        let one = try XCTUnwrap(Drive.read(info: info(model: "Disk", bus: "USB", smart: "Not Supported"), list: list))
        let again = try XCTUnwrap(Drive.read(info: info("disk7", model: "Disk", bus: "USB", smart: "Not Supported")))
        XCTAssertEqual(one.key.count, 16)
        XCTAssertNotEqual(one.key, again.key)
    }

    // MARK: Over time

    func testOneLineADay() throws {
        var log = HealthLog()
        var battery = Battery()
        battery.capacity = 91
        battery.cycles = 300
        var drive = Drive(id: "disk0", model: "SSD")
        drive.key = "a"
        drive.used = 2
        drive.written = 1_000
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertTrue(log.add(battery, [], at: start))
        XCTAssertFalse(log.add(battery, [], at: start.addingTimeInterval(60)))
        XCTAssertTrue(log.add(battery, [drive], at: start.addingTimeInterval(120)), "A disk connected later the same day")
        XCTAssertFalse(log.add(nil, [Drive(id: "disk1", model: "Silent")], at: start.addingTimeInterval(180)))
        XCTAssertEqual(log.entries.count, 1)
        XCTAssertNil(log.capacity)
        for day in 1...40 {
            battery.capacity = 91 - day / 20
            drive.written = 1_000 + Int64(day) * 50
            XCTAssertTrue(log.add(battery, [drive], at: start.addingTimeInterval(Double(day) * 86400)))
        }
        XCTAssertEqual(log.capacity?.first?.value, 91)
        XCTAssertEqual(log.capacity?.last?.value, 89)
        XCTAssertEqual(log.life("a")?.count, 41)
        XCTAssertNil(log.life("b"))
        XCTAssertEqual(log.pace("a"), 50)
        let copy = try JSONDecoder().decode(HealthLog.self, from: JSONEncoder().encode(log))
        XCTAssertEqual(copy, log)
        // A clock that goes back does not leave the days out of order.
        log.add(battery, [], at: start.addingTimeInterval(10 * 86400))
        XCTAssertEqual(log.entries.last?.day, log.entries.map(\.day).max())
    }

    func testTheRecordStaysSmall() {
        var log = HealthLog()
        var battery = Battery()
        battery.capacity = 90
        for day in 0..<2_000 { log.add(battery, [], at: Date(timeIntervalSince1970: Double(day) * 86400)) }
        XCTAssertLessThan(log.entries.count, 460)
        XCTAssertGreaterThan(log.entries.count, 400)
        XCTAssertEqual(log.entries.first?.day, 0)
        XCTAssertEqual(log.entries.map(\.day), log.entries.map(\.day).sorted())
    }

    func testEachVerdictIsNewsOnce() {
        var log = HealthLog()
        let good = Judgement(.good, "Fine."), bad = Judgement(.act, "Service.", alerts: true)
        XCTAssertTrue(log.isNews("battery", good))
        XCTAssertFalse(log.isNews("battery", good))
        XCTAssertTrue(log.isNews("battery", bad))
        XCTAssertFalse(log.isNews("battery", Judgement(nil, "Silent.")))
        XCTAssertFalse(log.isNews("battery", bad), "Silence in between does not repeat the alert")
        XCTAssertTrue(log.isNews("disk", bad))
    }

    /// A disk that already had a small problem still warns when its life is almost over.
    func testWearWarnsAlsoAfterASmallerProblem() {
        var log = HealthLog()
        var drive = Drive(id: "disk0", model: "Fast")
        drive.errors = 1
        drive.used = 40
        XCTAssertEqual(drive.judgement.verdict, .watch)
        XCTAssertFalse(drive.judgement.alerts)
        XCTAssertTrue(log.isNews("a", drive.judgement))
        // Apple puts the limit of the spare space at 99.
        drive.spare = 97
        drive.floor = 99
        drive.used = 80
        XCTAssertTrue(drive.judgement.alerts, drive.judgement.reason)
        XCTAssertTrue(log.isNews("a", drive.judgement))
        drive.used = 81
        XCTAssertFalse(log.isNews("a", drive.judgement), "Once, and not at each percent")
        drive.used = 100
        XCTAssertTrue(log.isNews("a", drive.judgement))
    }

    /// A battery that ran out may leave the clock in 2001 until there is a network.
    func testAWrongClockDoesNotEraseTheRecord() {
        var log = HealthLog()
        var battery = Battery()
        battery.capacity = 90
        func add(_ day: Int) -> Bool { log.add(battery, [], at: Date(timeIntervalSince1970: Double(day) * 86400)) }
        for day in 21_000..<21_184 { XCTAssertTrue(add(day)) }
        let before = log.entries
        XCTAssertFalse(add(11_323))
        XCTAssertEqual(log.entries, before)
        XCTAssertFalse(add(21_100), "Many days are the past, and the clock is what is wrong")
        XCTAssertEqual(log.entries, before)
        XCTAssertTrue(add(21_184))
        // A clock that was ahead leaves nothing behind.
        for day in 25_000..<25_020 { XCTAssertTrue(add(day)) }
        XCTAssertTrue(add(21_185))
        XCTAssertEqual(log.entries.last?.day, 21_185)
        XCTAssertEqual(log.entries.map(\.day), log.entries.map(\.day).sorted())
        XCTAssertEqual(log.entries.first?.day, 21_000, "Fewer lines, as for an old record, but the past is there")
        XCTAssertGreaterThan(log.entries.count, 25)
    }

    func testADiskThatDoesNotAnswerStaysInSight() throws {
        let list: [String: Any] = [
            "WholeDisks": ["disk4"],
            "AllDisksAndPartitions": [
                ["DeviceIdentifier": "disk4", "Size": 2_000_000_000_000, "Partitions": [["DeviceIdentifier": "disk4s1", "VolumeName": "Films", "MountPoint": "/Volumes/Films"]]]
            ],
        ]
        let drive = Drive.unanswered("disk4", list: try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0))
        XCTAssertEqual(drive.volumes, ["Films"])
        XCTAssertEqual(drive.size, 2_000_000_000_000)
        XCTAssertEqual(drive.judgement.verdict, .watch)
        XCTAssertFalse(drive.speaks)
        XCTAssertEqual(Drive.unanswered("disk9", list: nil).judgement.verdict, .watch)
    }
}
