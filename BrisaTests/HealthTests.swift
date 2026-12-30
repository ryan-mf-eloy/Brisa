import BrisaCore
import XCTest

/// The reading of the real machine, and the record and the alerts with readings made here.
@MainActor
final class HealthTests: XCTestCase {
    func testTheProbeAgreesWithThisMac() async throws {
        let began = Date()
        let reading = await HealthProbe().read(whole: true, sensor: nil)
        print("Health read in \(Date().timeIntervalSince(began)) s: \(reading.drives.count) disks, battery \(reading.battery != nil)")
        let list = await Command.run("/usr/sbin/diskutil", ["list", "-plist", "physical"])
        XCTAssertEqual(Set(reading.drives.map(\.id)), Set(Drive.identifiers(Data(list.out.utf8))))
        let first = try XCTUnwrap(reading.drives.first)
        XCTAssertTrue(first.inside, "The disk with macOS comes first")
        XCTAssertGreaterThan(first.size, 10_000_000_000)
        XCTAssertFalse(first.volumes.isEmpty, "The startup volume lives in it")
        for name in first.volumes { XCTAssertFalse(["Preboot", "Recovery", "VM", "Data", "Update"].contains(name)) }
        let entry = await Command.run("/usr/sbin/ioreg", ["-r", "-c", "AppleSmartBattery"])
        XCTAssertEqual(reading.battery != nil, !entry.out.isEmpty)
        if let battery = reading.battery {
            let report = await Command.run("/usr/sbin/system_profiler", ["SPPowerDataType"])
            if battery.official { XCTAssertTrue(report.out.contains("Maximum Capacity: \(battery.capacity ?? 0)%")) }
            XCTAssertNotNil(battery.charge)
        }
        XCTAssertFalse(reading.sample)
    }

    func testARecordForThisAccountOnly() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("deep/health.json")
        let probe = FixedHealth()
        let health = Health(probe: probe, file: file)
        await health.update()
        XCTAssertEqual(health.log.entries.count, 1)
        let rights = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(rights, 0o600)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("Family") || text.contains("FAST"), "No names in the record")
        XCTAssertEqual(Health(probe: probe, file: file).log, health.log)
        // Something else in the place of the record is ignored.
        try Data("{".utf8).write(to: file)
        XCTAssertEqual(Health(probe: probe, file: file).log.entries, [])
    }

    func testAlertsOncePerChangeOfVerdict() async throws {
        let probe = FixedHealth()
        let health = Health(probe: probe)
        var alerts = [(AlertKind, AlertLevel, String)]()
        health.alert = { kind, level, title, _ in alerts.append((kind, level, title)) }
        await health.update()
        XCTAssertEqual(alerts.count, 0)
        XCTAssertEqual(health.worst, .good)
        await probe.change { battery, drive in
            battery.condition = .service
            drive.smart = .failing
        }
        await health.update(whole: false)
        XCTAssertEqual(alerts.count, 0, "The light reading does not look at what changes in months")
        for _ in 0..<3 { await health.update() }
        XCTAssertEqual(alerts.map(\.0), [.battery, .drive])
        XCTAssertEqual(alerts.map(\.1), [.warning, .urgent])
        XCTAssertEqual(alerts.last?.2, "Family is failing")
        XCTAssertEqual(health.worst, .act)
        await probe.change { battery, drive in
            battery.condition = .normal
            battery.capacity = 70
            drive.smart = .verified
            drive.used = 93
        }
        await health.update()
        XCTAssertEqual(alerts.map(\.2).dropFirst(2), ["Family is wearing out"], "A worn battery is normal and only shows on the screen")
    }

    func testWhatTheAssistantsRead() async throws {
        let health = Health(probe: FixedHealth())
        XCTAssertEqual(health.summary, [])
        await health.update()
        XCTAssertEqual(health.summary.count, 2)
        XCTAssertEqual(
            health.summary[0],
            "Battery: 91% of its capacity when new, 287 of 1000 cycles, condition normal, 76% charged, charging, 31\u{00A0}°C")
        XCTAssertTrue(health.summary[1].hasPrefix("Disk FAST SSD: SSD, 2 TB, Thunderbolt, The disk reports no problem"), health.summary[1])
        XCTAssertFalse(health.summary.joined().contains("Family"), "The name of a volume may be the name of a person")
    }
}

private actor FixedHealth: HealthProviding {
    private var battery = Battery()
    private var drive = Drive(id: "disk4", model: "FAST SSD")
    init() {
        battery.capacity = 91
        battery.official = true
        battery.cycles = 287
        battery.limit = 1000
        battery.condition = .normal
        battery.charge = 76
        battery.flow = .charging
        battery.celsius = 31.2
        drive.volumes = ["Family"]
        drive.kind = .ssd
        drive.bus = "PCI-Express"
        drive.size = 2_000_000_000_000
        drive.smart = .verified
        drive.used = 3
        drive.written = 5_000_000_000_000
        drive.key = Drive(id: "disk4", model: "FAST SSD").id
    }
    func change(_ edit: @Sendable (inout Battery, inout Drive) -> Void) { edit(&battery, &drive) }
    func read(whole: Bool, sensor: Double?) -> HealthReading {
        HealthReading(date: Date(), battery: battery, drives: [drive])
    }
}
