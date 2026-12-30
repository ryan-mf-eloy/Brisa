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

    // MARK: Processes

    /// Only programs opened by the test are stopped.
    func testStoppingOurOwnPrograms() async throws {
        let monitor = Monitor()
        let calm = try open("/bin/sleep", ["120"])
        defer { calm.terminate() }
        let row = try await find(calm, monitor)
        XCTAssertEqual(row.stop, .stop)
        XCTAssertEqual(row.path, "/bin/sleep")
        await monitor.end(row)
        calm.waitUntilExit()
        XCTAssertEqual(calm.terminationReason, .uncaughtSignal)
        XCTAssertEqual(monitor.message?.good, true)
        // The same row again: the program is gone, and its number may belong to another one by now.
        await monitor.end(row, force: true)
        XCTAssertEqual(monitor.message?.text, "sleep is not running anymore.")
    }

    func testForcingOnlyAfterARequestWithoutAnswer() async throws {
        let monitor = Monitor()
        let deaf = try open("/bin/sh", ["-c", "trap '' TERM; while :; do sleep 1; done"])
        defer { kill(deaf.processIdentifier, SIGKILL) }
        try await Task.sleep(for: .milliseconds(500))
        let row = try await find(deaf, monitor)
        await monitor.end(row)
        XCTAssertTrue(deaf.isRunning)
        XCTAssertTrue(monitor.stubborn.contains(row.id))
        XCTAssertEqual(monitor.message?.good, false)
        await monitor.end(row, force: true)
        deaf.waitUntilExit()
        XCTAssertFalse(monitor.stubborn.contains(row.id))
    }

    func testTheSystemAndBrisaAreProtected() async throws {
        let monitor = Monitor()
        await monitor.refreshProcesses()
        let mine = try XCTUnwrap(monitor.rows.first { $0.id.pid == ProcessInfo.processInfo.processIdentifier })
        XCTAssertFalse(mine.stop.allowed)
        for row in monitor.rows where row.uid != getuid() || row.path.hasPrefix("/usr/libexec/") {
            XCTAssertFalse(row.stop.allowed, row.name)
        }
        XCTAssertFalse(monitor.rows.contains { $0.path.contains("/CoreServices/") && $0.stop.allowed })
        // A refusal does not reach the process.
        await monitor.end(mine)
        XCTAssertEqual(monitor.message?.good, false)
        XCTAssertNotEqual(br_process_stop(1, 0, 0), 0)
        XCTAssertNotEqual(br_process_stop(mine.id.pid, mine.id.start, 0), 0)
    }

    private func open(_ path: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        return process
    }
    private func find(_ process: Process, _ monitor: Monitor) async throws -> ProcessRow {
        await monitor.refreshProcesses()
        return try XCTUnwrap(monitor.rows.first { $0.id.pid == process.processIdentifier })
    }

    // MARK: Network

    /// The same answers by other means: the commands that come with macOS.
    func testNetworkAgreesWithTheSystem() async throws {
        let now = NetworkProbe().read()
        XCTAssertTrue(now.connections.contains { $0.ipv4.contains("127.0.0.1") })
        let route = try output("/sbin/route", ["-n", "get", "default"])
        func field(_ name: String) -> String? {
            route.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix(name + ":") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        let main = try XCTUnwrap(field("interface"), route)
        let primary = try XCTUnwrap(now.primary)
        XCTAssertEqual(primary.id, main)
        XCTAssertEqual(now.physical?.id, main)
        XCTAssertEqual(now.router, field("gateway"))
        XCTAssertTrue(now.outgoing.contains(where: primary.ipv4.contains))
        let details = try output("/sbin/ifconfig", [main])
        for address in primary.ipv4 { XCTAssertTrue(details.contains("inet \(address) "), details) }
        if let hardware = primary.hardware { XCTAssertTrue(details.contains(hardware)) }
        XCTAssertGreaterThan(primary.received, 0)
        XCTAssertFalse(now.dns.isEmpty)
        print("Network:", primary.title, primary.id, "tunnels:", now.tunnels.count, "Wi-Fi:", now.radio as Any)

        let monitor = NetworkMonitor()
        await monitor.update()
        try await Task.sleep(for: .milliseconds(1300))
        await monitor.update()
        XCTAssertEqual(monitor.traffic.count, 1)
        XCTAssertEqual(monitor.outside, .unknown, "Nothing is asked outside without a click")
    }

    /// With a VPN on, the tunnel is the main interface and the radio is still under it.
    func testTheRadioStaysUnderAVPN() {
        func link(_ id: String, _ kind: Connection.Kind, _ address: String) -> Connection {
            Connection(id: id, title: id, kind: kind, ipv4: address.isEmpty ? [] : [address], ipv6: [], active: true)
        }
        var now = NetworkSnapshot()
        let tunnel = link("utun4", .tunnel, "10.8.0.2")
        now.connections = [link("en5", .wired, ""), tunnel, link("en0", .wifi, "192.168.0.9"), link("bridge0", .bridge, "192.168.2.1")]
        now.primary = tunnel
        XCTAssertEqual(now.physical?.id, "en0")
        now.primary = now.connections[2]
        XCTAssertEqual(now.physical?.id, "en0")
        XCTAssertNil(NetworkSnapshot().physical)
    }

    private func output(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Assistants

    func testAssistantReadsWithoutAddressesOrNames() async throws {
        let bridge = BridgeHost.make()
        for tool in ["mac_overview", "top_processes", "temperature", "health", "network", "recent_alerts"] {
            let answer = await bridge.answer(
                "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"\(tool)\"}}")
            let text = try XCTUnwrap(answer)
            XCTAssertTrue(text.contains("\"isError\":false"), text)
            XCTAssertFalse(text.contains(NSHomeDirectory()), tool)
            for address in NetworkProbe().read().outgoing { XCTAssertFalse(text.contains(address), tool) }
            print(tool, text.prefix(400))
        }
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
        let service = TrashService(allowed: { path, _ in path == test.path ? .free : .blocked }) { url in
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
