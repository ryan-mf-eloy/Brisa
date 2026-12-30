import AppKit
import BrisaCore
import Network
import XCTest
import os

/// The alerts on real macOS: the readings that feed them, their pace, and what happens with the list.
@MainActor
final class AlertTests: XCTestCase {
    // MARK: Readings of the Mac

    /// A real connection inside this Mac, seen in the list of the kernel.
    func testConnectionsAreReadFromTheKernel() async throws {
        let server = try Server(pieces: ["HTTP/1.0 200 OK\r\n\r\n<TITLE>Success</TITLE>"], closes: true)
        defer { server.stop() }
        let port = try await server.port()
        let link = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        link.start(queue: .global())
        defer { link.cancel() }
        let mark = UInt16(port.rawValue).bigEndian
        func mine() -> Wire? { WireProbe.read().first { $0.host == "127.0.0.1" && $0.id.hasSuffix("-\(mark)") } }
        for _ in 0..<50 where mine()?.open != true { try await Task.sleep(for: .milliseconds(100)) }
        let first = try XCTUnwrap(mine(), "\(WireProbe.read().count) connections and not this one")
        XCTAssertTrue(first.open)
        XCTAssertEqual(first.again, 0)
        XCTAssertTrue((0..<1).contains(first.delay), "\(first.delay) s inside the same Mac")
        try await Task.sleep(for: .milliseconds(60))
        link.send(content: Data(TestPage.request.utf8), completion: .idempotent)
        for _ in 0..<50 where mine()?.heard == first.heard { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotEqual(mine()?.heard, first.heard, "Something arrived, and the kernel says when")
        // Inside the Mac is not outside.
        var watch = WireWatch()
        _ = watch.look([first], awake: 0)
        XCTAssertEqual(watch.look(mine().map { [$0] } ?? [], awake: 5).heard, 0)
        // Broken data stops the reading and nothing else.
        XCTAssertEqual([UInt8](repeating: 0, count: 3).withUnsafeBytes { WireProbe.decode($0) }, [])
        XCTAssertEqual([UInt8](repeating: 255, count: 4000).withUnsafeBytes { WireProbe.decode($0) }, [])
    }

    func testLinksAreTheOnesWithSomethingAtTheOtherEnd() throws {
        let links = WireProbe.links()
        let main = NetworkProbe().read()
        print("Links: \(links.sorted()), way out: \(main.primary?.id ?? "none"), proxy: \(WireProbe.proxied())")
        if let id = main.physical?.id, main.physical?.usable == true { XCTAssertTrue(links.contains(id)) }
        XCTAssertFalse(links.contains("lo0"))
    }

    /// The file that the block of Brisa puts in the network is not a proxy of a company, so the connection is still followed.
    func testTheBlockOfBrisaIsNotAProxy() {
        func proxied(_ file: String) -> Bool { WireProbe.proxied(["ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": file]) }
        XCTAssertFalse(proxied(BlockPlan.automaticFile(["example.com"])))
        XCTAssertTrue(proxied("http://proxy.example/a.pac"))
        XCTAssertTrue(WireProbe.proxied(["HTTPSEnable": 1]))
        XCTAssertFalse(WireProbe.proxied([:]))
    }

    /// The page is asked to a server of the test, not to Apple. The answer comes in pieces, as on a bad line, where each
    /// piece alone could look like the page of a hotel.
    func testPageSaysWhoAnswers() async throws {
        let head = "HTTP/1.1 200 OK\r\ncontent-length: 69\r\ncache-control: max-age=31536000\r\ncontent-type: text/html\r\n"
            + "via: http/1.1 edge-fx-044.ts.apple.com (acdn/29.17865)\r\nx-cache: hit-fresh\r\naccess-control-allow-origin: *\r\n"
            + "connection: close\r\n\r\n"
        XCTAssertGreaterThan(head.utf8.count, 200)
        let body = "<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>\n"
        let cases: [(name: String, pieces: [String]?, closes: Bool, answer: LinkAnswer)] = [
            ("at once", [head + body], true, .yes),
            ("headers and then the page", [head, body], true, .yes),
            ("cut in the middle of both", [String(head.prefix(40)), String(head.dropFirst(40)), "<HTML><HEAD><TITLE>Suc", "cess</TITLE>"], false, .yes),
            ("a hotel that sends to its page", ["HTTP/1.1 302 Found\r\nLocation: http://hotel.example/\r\n\r\n"], true, .signIn),
            ("a hotel with its own page", ["HTTP/1.1 200 OK\r\n\r\n<html>Wel", "come</html>"], true, .signIn),
            ("a server that is busy", ["HTTP/1.1 503 Service Unavailable\r\n\r\n", "Try again later"], true, .unknown),
            ("closed after the headers", [head], true, .unknown),
            ("silent after the headers", [head], false, .unknown),
            ("silent", nil, false, .none),
        ]
        for item in cases {
            let server = try Server(pieces: item.pieces, closes: item.closes)
            let port = try await server.port().rawValue
            let began = Date()
            let answer = await WireProbe.ask(host: "127.0.0.1", port: port, patience: 3)
            XCTAssertEqual(answer, item.answer, item.name)
            XCTAssertLessThan(Date().timeIntervalSince(began), 8, item.name)
            XCTAssertTrue(server.heard.withLock { $0 }.contains("Host: captive.apple.com"), item.name)
            server.stop()
        }
    }

    /// One complete look at this Mac, and what it costs.
    func testRealLookAndItsCost() async throws {
        var now = Date()
        var awake: TimeInterval = 1000
        let watch = AlertWatch(clock: { (now, awake) })
        watch.groups = Set(AlertGroup.allCases)
        watch.usesPage = false
        var said = [AlertChange]()
        watch.report = { changes, _ in said += changes }
        func spent() -> Double {
            var use = rusage()
            getrusage(RUSAGE_SELF, &use)
            return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
        }
        for (name, step) in [("only what is read each time", 1.0), ("everything", 60.0)] {
            let start = spent()
            for _ in 0..<20 {
                now += step
                awake += step
                await watch.look()
            }
            print("Alerts: \(name), \(String(format: "%.1f", (spent() - start) / 20 * 1000)) ms of processor for each look")
        }
        XCTAssertEqual(watch.looks, 40)
        let orders: [(String, AlertSource.Order)] = [
            ("processor and memory", .init(load: true)), ("programs", .init(programs: true)), ("space", .init(space: true)),
            ("network", .init(network: true)), ("connections", .init(wires: true)),
        ]
        for (name, order) in orders {
            let start = spent()
            for _ in 0..<20 { _ = AlertSource.mac.read(order) }
            print("Alerts: \(name), \(String(format: "%.2f", (spent() - start) / 20 * 1000)) ms")
        }
        print("Alerts said: \(said)")
    }

    // MARK: Pace

    /// A Mac of the test, with a clock of its own, that writes down what was asked.
    private final class FakeMac: Sendable {
        struct State: Sendable {
            var busy = 5.0
            var pressure = "Normal"
            var ticks: UInt64 = 0, idle: UInt64 = 0, seconds = 0.0
            var wires = [Wire]()
            var free: Int64 = 200_000_000_000
            var page = LinkAnswer.yes
            var orders = [AlertSource.Order]()
            var pages = 0
        }
        let state = OSAllocatedUnfairLock(initialState: State())
        var source: AlertSource {
            AlertSource(
                read: { [state] order in
                    state.withLock { mac in
                        mac.orders.append(order)
                        // Fifteen seconds of ticks for each look.
                        let part = UInt64(mac.busy * 15)
                        mac.ticks += part
                        mac.idle += 1500 - part
                        mac.seconds += 15
                        var answer = AlertSource.Answer()
                        if order.load {
                            answer.reading = Reading(
                                ticks: Ticks(user: mac.ticks, system: 0, nice: 0, idle: mac.idle), ram: 1, total: 2,
                                pressure: mac.pressure)
                        }
                        if order.programs {
                            answer.rows = [
                                ProcessRow(
                                    id: .init(pid: 99_999, start: 1), uid: getuid(), bytes: 5_000_000_000, seconds: mac.seconds * 3,
                                    name: "helper", path: "/Applications/Studio.app/Contents/MacOS/helper")
                            ]
                        }
                        if order.space { answer.volume = Volume(total: 500_000_000_000, free: mac.free) }
                        if order.wires { answer.wires = mac.wires }
                        if order.network {
                            var network = NetworkSnapshot()
                            let link = Connection(id: "en0", title: "Wi-Fi", kind: .wifi, ipv4: ["192.168.0.2"], ipv6: [], active: true)
                            network.connections = [link]
                            network.primary = link
                            answer.network = network
                            answer.links = ["en0"]
                        }
                        return answer
                    }
                },
                page: { [state] in state.withLock { $0.pages += 1; return $0.page } }, heat: { .nominal })
        }
        func set(_ change: @Sendable (inout State) -> Void) { state.withLock { change(&$0) } }
        var orders: [AlertSource.Order] { state.withLock { $0.orders } }
        var pages: Int { state.withLock { $0.pages } }
    }

    /// Runs a watch over that Mac for some minutes that go by at once.
    private func run(_ watch: AlertWatch, _ time: Clock, minutes: Double) async {
        for _ in 0..<Int(minutes * 4) {
            time.date += 15
            time.awake += 15
            await watch.look()
        }
    }
    @MainActor private final class Clock {
        var date = Date()
        var awake: TimeInterval = 1000
    }

    func testOnlyWhatIsDueIsRead() async {
        let mac = FakeMac()
        let time = Clock()
        let watch = AlertWatch(source: mac.source, clock: { (time.date, time.awake) })
        var said = [AlertChange]()
        watch.report = { changes, _ in said += changes }
        watch.groups = Set(AlertGroup.allCases)
        watch.follow(.available)
        await run(watch, time, minutes: 10)
        XCTAssertEqual(mac.orders.count, 40)
        XCTAssertEqual(mac.orders.count { $0.programs }, 0, "Nobody looks for a heavy program on a quiet Mac")
        XCTAssertEqual(mac.orders.count { $0.space }, 2, "A disk with a lot of space is seldom read")
        XCTAssertEqual(mac.orders.count { $0.network }, 10)
        XCTAssertEqual(mac.pages, 0, "Nothing left the Mac")
        XCTAssertEqual(said, [])
        // Then it works for minutes, and the program is found by the name of its app.
        mac.set { $0.busy = 97 }
        await run(watch, time, minutes: 7)
        guard case .begins(let fact)? = said.first else { return XCTFail("\(said)") }
        XCTAssertEqual(fact.key, "processor")
        XCTAssertTrue(fact.text.hasPrefix("Studio is using most"), fact.text)
        XCTAssertLessThanOrEqual(mac.orders.count { $0.programs }, 8)
        // What nobody wants to hear is not read.
        let before = mac.orders.count
        watch.groups = [.hardware]
        await run(watch, time, minutes: 2)
        XCTAssertFalse(mac.orders[before...].contains { $0.load || $0.programs || $0.network || $0.wires })
        // A disk that gets full is read more often.
        let disk = mac.orders.count
        mac.set { $0.free = 25_000_000_000 }
        await run(watch, time, minutes: 10)
        XCTAssertGreaterThanOrEqual(mac.orders[disk...].count { $0.space }, 5)
        // The worst of the memory comes with a name at once.
        said = []
        watch.groups = [.performance]
        mac.set { $0.busy = 3; $0.pressure = "Critical" }
        await run(watch, time, minutes: 0.5)
        guard case .begins(let full)? = said.first else { return XCTFail("\(said)") }
        XCTAssertEqual(full.level, .urgent)
        XCTAssertTrue(full.text.hasPrefix("Studio uses the most, 5 GB."), full.text)
    }

    func testAppleIsAskedOnlyWhenNobodyAnswers() async {
        @Sendable nonisolated func wires(_ again: Int, heard: UInt32) -> [Wire] {
            ["17.0.0.1", "140.82.0.1", "151.101.0.1"].map { Wire(id: $0, host: $0, open: true, again: again, delay: 0.05, heard: heard) }
        }
        let mac = FakeMac()
        let time = Clock()
        let watch = AlertWatch(source: mac.source, clock: { (time.date, time.awake) })
        var said = [AlertChange]()
        watch.report = { changes, _ in said += changes }
        watch.groups = [.connection]
        watch.follow(.available)
        mac.set { $0.wires = wires(0, heard: 1) }
        await run(watch, time, minutes: 3)
        XCTAssertEqual(mac.pages, 0)
        // One server that does not answer, on a connection that works.
        mac.set { $0.wires = wires(3, heard: 1) }
        await run(watch, time, minutes: 1)
        XCTAssertEqual(mac.pages, 1)
        XCTAssertEqual(said, [], "Apple answered, so it was only that server")
        // And now nobody. After a false alarm, Brisa waits some minutes before it asks again.
        mac.set { $0.page = .none }
        await run(watch, time, minutes: 3)
        XCTAssertEqual(mac.pages, 1)
        await run(watch, time, minutes: 4)
        guard case .begins(let fact)? = said.first else { return XCTFail("\(said)") }
        XCTAssertEqual(fact.title, "No internet")
        XCTAssertLessThanOrEqual(mac.pages, 6, "Less than twice a minute")
        mac.set { $0.wires = wires(0, heard: 2) }
        await run(watch, time, minutes: 0.5)
        guard case .ends("internet", let news)? = said.last else { return XCTFail("\(said)") }
        XCTAssertEqual(news?.title, "The internet is back")
        // The person may keep even that inside the Mac. Then it takes more servers and more time.
        let asked = mac.pages
        said = []
        watch.usesPage = false
        time.awake += 4000
        time.date += 4000
        mac.set { $0.wires = wires(5, heard: 2) }
        await run(watch, time, minutes: 1.25)
        XCTAssertEqual(said, [])
        await run(watch, time, minutes: 2)
        XCTAssertEqual(said.count, 1)
        XCTAssertEqual(mac.pages, asked)
        // A Mac that wakes up finds every old connection silent, and that says nothing.
        watch.usesPage = true
        time.date += 8 * 3600
        await run(watch, time, minutes: 0.25)
        XCTAssertEqual(mac.pages, asked)
    }

    /// A busy server on the way is neither a sign-in nor an outage, and it does not end one.
    func testAnAnswerNobodyUnderstandsChangesNothing() async {
        let mac = FakeMac()
        let time = Clock()
        let watch = AlertWatch(source: mac.source, clock: { (time.date, time.awake) })
        var said = [AlertChange]()
        watch.report = { changes, _ in said += changes }
        watch.groups = [.connection]
        watch.follow(.available)
        await run(watch, time, minutes: 2)
        mac.set { mac in
            mac.page = .unknown
            mac.wires = ["17.0.0.1", "140.82.0.1"].map { Wire(id: $0, host: $0, open: true, again: 4, delay: 0.05, heard: 1) }
        }
        await run(watch, time, minutes: 12)
        XCTAssertEqual(said, [])
        XCTAssertTrue((2...3).contains(mac.pages), "\(mac.pages) times in 12 minutes")
        mac.set { $0.page = .none }
        await run(watch, time, minutes: 16)
        XCTAssertEqual(said.count, 1)
        mac.set { $0.page = .unknown }
        await run(watch, time, minutes: 10)
        XCTAssertEqual(said.count, 1, "Still away, and nobody says that it is back")
    }

    func testNothingRunsWhenAlertsAreOff() async throws {
        let mac = FakeMac()
        let watch = AlertWatch(source: mac.source)
        let alerts = Alerts(file: nil, store: nil, herald: nil, watch: watch)
        XCTAssertFalse(watch.running)
        alerts.start()
        XCTAssertTrue(watch.running)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertGreaterThan(mac.orders.count, 0)
        alerts.on = false
        XCTAssertFalse(watch.running)
        let count = mac.orders.count
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(mac.orders.count, count)
        alerts.on = true
        XCTAssertTrue(watch.running)
        // The files that enter are looked at by another part of the app. The watch over the Mac has nothing to do.
        for group in AlertGroup.allCases where group != .security { alerts.set(group, false) }
        XCTAssertFalse(watch.running)
        XCTAssertTrue(alerts.hears(.security))
    }

    // MARK: List

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAlertsStayAndAreSaidOnce() throws {
        let file = AlertFile(try folder().appendingPathComponent("alerts.json"))
        let alerts = Alerts(file: file, store: nil, herald: nil, watch: nil)
        alerts.isShowing = { true }
        alerts.start()
        XCTAssertEqual(alerts.unread, 0)
        alerts.raise(.threat, .urgent, "A threat was found", "In Downloads.")
        alerts.raise(.threat, .urgent, "A threat was found", "In Downloads.")
        alerts.raise(.battery, .warning, "The battery needs service", "")
        XCTAssertEqual(alerts.notes.map(\.kind), [.battery, .threat])
        XCTAssertEqual(alerts.unread, 2)
        XCTAssertEqual(alerts.fresh?.kind, .battery)
        var opened = [AlertKind]()
        alerts.go = { kind, _ in opened.append(kind) }
        alerts.open(alerts.notes[1])
        XCTAssertEqual(opened, [.threat])
        XCTAssertEqual(alerts.unread, 1)
        // The next time the app opens.
        let next = Alerts(file: file, store: nil, herald: nil, watch: nil)
        next.start()
        XCTAssertEqual(next.notes.map(\.title), ["The battery needs service", "A threat was found"])
        XCTAssertEqual(next.unread, 1)
        XCTAssertNil(next.fresh)
        next.set(.security, false)
        next.raise(.threat, .urgent, "Another", "")
        next.on = false
        next.raise(.battery, .urgent, "Another", "")
        XCTAssertEqual(next.notes.count, 2, "What the person turned off stays off")
        next.clear()
        XCTAssertEqual(file.load().notes, [])
    }

    func testChoicesAreKept() throws {
        let name = "org.brisa.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let alerts = Alerts(file: nil, store: store, herald: nil, watch: nil)
        XCTAssertTrue(alerts.on)
        alerts.set(.connection, false)
        alerts.usesPage = false
        alerts.on = false
        let next = Alerts(file: nil, store: store, herald: nil, watch: nil)
        XCTAssertFalse(next.on)
        XCTAssertFalse(next.usesPage)
        XCTAssertEqual(next.silent, [.connection])
    }

    func testAnAlertThatEndsAndOneThatIsSilenced() throws {
        let alerts = Alerts(file: nil, store: nil, herald: nil, watch: nil)
        alerts.isShowing = { true }
        alerts.start()
        let now = Date()
        let link = fact("internet", .connection, "No internet")
        alerts.apply([.begins(link)], now)
        XCTAssertEqual(alerts.fresh?.title, "No internet")
        alerts.apply([.ends("internet", fact("internet", .connection, "The internet is back"))], now + 60)
        XCTAssertEqual(alerts.fresh?.title, "The internet is back")
        XCTAssertEqual(alerts.notes.count, 1, "The list keeps one line for the whole story")
        XCTAssertNotNil(alerts.notes[0].ended)
        XCTAssertEqual(alerts.unread, 0)
        // One that got worse has two lines, and both end together.
        alerts.apply([.begins(fact("space", .space, "The disk is getting full"))], now)
        alerts.apply([.begins(fact("space", .space, "The disk is almost full"))], now + 60)
        XCTAssertEqual(alerts.unread, 2)
        alerts.apply([.ends("space", nil)], now + 120)
        XCTAssertEqual(alerts.unread, 0, "The bell and the dot go away")
        alerts.apply([.begins(fact("program:node", .processor, "node is working hard"))], now)
        XCTAssertEqual(Alerts.subject("program:node"), "node")
        XCTAssertNil(Alerts.subject("internet"))
        alerts.mute("program:node")
        XCTAssertEqual(alerts.log.muted, ["program:node": "node"])
        XCTAssertEqual(alerts.unread, 0)
        XCTAssertNil(alerts.fresh)
        alerts.unmuteAll()
        XCTAssertEqual(alerts.log.muted, [:])
    }
    private func fact(_ key: String, _ kind: AlertKind, _ title: String) -> AlertFact {
        AlertFact(key: key, kind: kind, level: .warning, title: title, text: "")
    }
}

/// A server inside this Mac that gives the answer of the test, or none. The pieces leave apart from each other, as when
/// they travel in different packets.
private final class Server: Sendable {
    let heard = OSAllocatedUnfairLock(initialState: "")
    private let listener: NWListener
    /// Kept, because a connection that nobody holds would close by itself.
    private let links = OSAllocatedUnfairLock(initialState: [NWConnection]())
    /// - Parameter closes: hangs up after the last piece.
    init(pieces: [String]?, closes: Bool) throws {
        let settings = NWParameters.tcp
        settings.requiredInterfaceType = .loopback
        listener = try NWListener(using: settings)
        listener.newConnectionHandler = { [heard, links] link in
            links.withLock { $0.append(link) }
            link.start(queue: .global())
            link.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                heard.withLock { $0 += String(decoding: data ?? Data(), as: UTF8.self) }
                guard let pieces else { return }
                Self.send(pieces, closes, link)
            }
        }
        listener.start(queue: .global())
    }
    private static func send(_ pieces: [String], _ closes: Bool, _ link: NWConnection) {
        guard let first = pieces.first else {
            if closes { link.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent) }
            return
        }
        link.send(
            content: Data(first.utf8),
            completion: .contentProcessed { _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { send(Array(pieces.dropFirst()), closes, link) }
            })
    }
    func port() async throws -> NWEndpoint.Port {
        for _ in 0..<50 {
            if case .ready = listener.state, let port = listener.port { return port }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Problem("The server of the test did not open")
    }
    func stop() {
        listener.cancel()
        links.withLock { $0.forEach { $0.cancel() } }
    }
}
