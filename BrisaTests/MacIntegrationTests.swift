import BrisaCore
import Foundation
import XCTest

@MainActor
final class MacIntegrationTests: XCTestCase {
    func testRealSystemSamples() async throws {
        let system = SystemProbe()
        let first = system.read()
        try await Task.sleep(for: .milliseconds(400))
        var second = system.read()
        // The system may repeat the last counters for a moment. They may never go back.
        for _ in 0..<10 where second.ticks == first.ticks {
            try await Task.sleep(for: .milliseconds(400))
            second = system.read()
        }
        let value = try XCTUnwrap(
            second.ticks?.percent(since: first.ticks),
            "\(String(describing: first.ticks)) → \(String(describing: second.ticks))")
        XCTAssertTrue((0...100).contains(value))
        let used = try XCTUnwrap(second.ram)
        XCTAssertTrue((1...second.total).contains(used))
        let volume = try XCTUnwrap(system.volume())
        XCTAssertEqual(volume.used + volume.free, volume.total)
        let mine = ProcessInfo.processInfo.processIdentifier
        XCTAssertTrue(ProcessProbe().read().0.contains { $0.id.pid == mine && $0.bytes > 0 })
    }

    /// Machines without sensors are valid: the reading comes empty instead of failing or inventing values.
    func testRealSensorsAreEmptyOrPlausible() async throws {
        let probe = HeatProbe()
        let first = await probe.read()
        let second = await probe.read()
        XCTAssertEqual(first.state.rawValue, ProcessInfo.processInfo.thermalState.rawValue)
        for reading in [first, second] {
            XCTAssertFalse(reading.sample)
            XCTAssertGreaterThanOrEqual(reading.unknown, 0)
            XCTAssertEqual(Set(reading.sensors.map(\.id)).count, reading.sensors.count)
            for sensor in reading.sensors { XCTAssertTrue((0...125).contains(sensor.celsius), sensor.label.key) }
            for fan in reading.fans { XCTAssertTrue((0...20_000).contains(fan.rpm)) }
            if let limit = reading.speedLimit { XCTAssertTrue((0...100).contains(limit)) }
        }
        let list = second.sensors.map { "\($0.label.part.name) · \($0.label.name) [\($0.label.key)] \($0.celsius)" }
        let limit = second.speedLimit.map(String.init) ?? "not reported"
        print("Sensors: \(list.count), unknown: \(second.unknown), fans: \(second.fans.map(\.rpm)),",
            "heat: \(second.state.name), speed limit: \(limit)")
        list.forEach { print("  " + $0) }
    }

    func testHeatMonitorFollowsTheProbe() async throws {
        let labels = SensorCatalog.labels(controller: ["TB0T", "Tg0f", "Tp01"], events: [], appleSilicon: true)
        let monitor = HeatMonitor(probe: FixedHeat(labels: labels))
        XCTAssertNil(monitor.main)
        await monitor.update()
        XCTAssertEqual(monitor.main, .cpu)
        XCTAssertEqual(monitor.reading?.parts, [.cpu, .gpu, .battery])
        XCTAssertEqual(monitor.reading?.hottest(.gpu), 48)
        XCTAssertNil(monitor.reading?.hottest(.storage))
        XCTAssertEqual(monitor.log.points.count, 1)
        let since = try XCTUnwrap(monitor.log.since)
        monitor.resetExtremes()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(monitor.log.since), since)
        XCTAssertEqual(monitor.log.extremes.count, 4)
        // A hidden window reads nothing.
        await monitor.run(while: false)
        XCTAssertEqual(monitor.log.points.count, 1)
        XCTAssertNil(HeatMonitor(probe: FixedHeat(labels: [])).main)
    }

    func testTrashAndRestoreOnlyOurFixture() async throws {
        let fm = FileManager.default
        let root = try realTemporaryDirectory().appendingPathComponent("Brisa-" + UUID().uuidString, isDirectory: true)
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let test = downloads.appendingPathComponent(UUID().uuidString + ".dmg")
        let payload = Data("Brisa test file".utf8)
        try payload.write(to: test, options: .withoutOverwriting)
        let scope = Scope(home: root.path, roots: [downloads.path])
        let index = try FileIndex()
        let status = try await index.scan(scope)
        let page = try await index.candidates(Query())
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.path, test.path)
        let review = try XCTUnwrap(Review(items: [item], criteria: Criteria(), scope: scope, scan: status))
        let service = TrashService(allowed: { path, _ in path == test.path }) { url in
            guard url.path == test.path else { throw CocoaError(.fileWriteNoPermission) }
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            let returned = try XCTUnwrap(trashed) as URL
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            try FileManager.default.moveItem(at: returned, to: test)
            return nil
        }
        let outcome = service.perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertEqual(outcome.count, 1)
        XCTAssertNil(outcome.first?.failure)
        XCTAssertEqual(try Data(contentsOf: test), payload)
    }
}

private struct FixedHeat: HeatProviding {
    let labels: [SensorLabel]
    func read() async -> HeatReading {
        let values = ["smc:TB0T": 31.0, "smc:Tg0f": 48, "smc:Tp01": 61]
        return HeatReading(
            id: Date(), sensors: SensorCatalog.sensors(labels, values: values),
            fans: [Fan(id: 0, rpm: 1800, limits: nil)], state: .nominal, speedLimit: nil, unknown: 0)
    }
}
