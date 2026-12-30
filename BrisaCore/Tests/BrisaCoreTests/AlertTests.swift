import Foundation
import XCTest

@testable import BrisaCore

/// The rules of the alerts, with invented readings and an invented clock.
final class AlertTests: XCTestCase {
    /// A Mac that is read every few seconds.
    private struct Mac {
        var rules = AlertRules()
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        var awake: TimeInterval = 5000
        var said = [AlertFact]()
        var over = [String](), left = [String]()
        var news = [AlertFact]()

        /// Open for a while, with nothing wrong.
        init(memory: AlertMemory = AlertMemory(), muted: Set<String> = []) {
            rules = AlertRules(memory: memory)
            rules.muted = muted
            run(120) { $0.link = .fine }
        }
        mutating func run(_ seconds: TimeInterval, every step: TimeInterval = 15, _ set: (inout MacLook) -> Void) {
            var rest = seconds
            while rest > 0 {
                let part = min(step, rest)
                rest -= part
                date += part
                awake += part
                var look = MacLook(date: date, awake: awake)
                look.programsFor = part
                set(&look)
                for change in rules.look(look) {
                    switch change {
                    case .begins(let fact): said.append(fact)
                    case .ends(let key, let fact):
                        over.append(key)
                        if let fact { news.append(fact) }
                    case .left(let key): left.append(key)
                    }
                }
            }
        }
        /// The clock goes on and the Mac does not.
        mutating func sleep(_ seconds: TimeInterval) { date += seconds }
        var titles: [String] { said.map(\.title) }
    }
    private let GB: Int64 = 1_000_000_000

    private func program(_ name: String, _ cores: Double, gigabytes: Double = 0.1, front: Bool = false, stoppable: Bool = true) -> Program {
        Program(id: name + "-1", name: name, cores: cores, bytes: Int64(gigabytes * 1e9), front: front, stoppable: stoppable)
    }

    // MARK: Processor

    func testBusyProcessorIsSaidOnceWithTheProgramBehind() {
        var mac = Mac()
        let list = [program("Blender", 6), program("Notes", 0.2)]
        mac.run(280) { $0.cpu = 97; $0.programs = list }
        XCTAssertEqual(mac.titles, [], "Less than five minutes is normal work")
        mac.run(3600) { $0.cpu = 97; $0.programs = list }
        XCTAssertEqual(mac.titles, ["Your Mac is very busy"], "Once, whatever the time it lasts")
        XCTAssertTrue(mac.said[0].text.hasPrefix("Blender is using most of the processor."))
        XCTAssertEqual(mac.said[0].level, .warning)
        // Between the two limits it is still the same episode.
        mac.run(600) { $0.cpu = 78; $0.programs = [] }
        XCTAssertEqual(mac.over, [])
        mac.run(75) { $0.cpu = 20; $0.programs = [] }
        XCTAssertEqual(mac.over, ["processor"])
        XCTAssertEqual(mac.news, [])
    }

    func testAPauseStartsTheCountAgain() {
        var mac = Mac()
        for _ in 0..<6 {
            mac.run(240) { $0.cpu = 99; $0.programs = [self.program("Blender", 6)] }
            mac.run(15) { $0.cpu = 30; $0.programs = [] }
        }
        XCTAssertEqual(mac.titles, [])
    }

    func testTheSameAlertRestsBeforeItSpeaksAgain() {
        var mac = Mac()
        let list = [program("Blender", 6)]
        for _ in 0..<3 {
            mac.run(400) { $0.cpu = 99; $0.programs = list }
            mac.run(300) { $0.cpu = 5; $0.programs = [] }
        }
        XCTAssertEqual(mac.titles.count, 1)
        mac.run(6 * 3600) { $0.cpu = 5; $0.programs = [] }
        mac.run(400) { $0.cpu = 99; $0.programs = list }
        XCTAssertEqual(mac.titles.count, 2)
    }

    func testWhatThePersonSeesMayWorkLonger() {
        var mac = Mac()
        mac.run(14 * 60) { $0.cpu = 99; $0.programs = [self.program("Game", 7, front: true)] }
        XCTAssertEqual(mac.titles, [])
        mac.run(3 * 60) { $0.cpu = 99; $0.programs = [self.program("Game", 7, front: true)] }
        XCTAssertEqual(mac.titles, ["Your Mac is very busy"])
    }

    func testWordsForTheProcessor() {
        XCTAssertEqual(
            AlertRules.behind([program("mds_stores", 3, stoppable: false), program("Notes", 0.1)]),
            "macOS is doing work of its own (mds_stores). It usually ends by itself.")
        XCTAssertEqual(
            AlertRules.behind([program("A", 1), program("B", 1.2), program("C", 0.9), program("D", 0.8)]),
            "Several programs are working at the same time. B and A use the most.")
        // The helpers of a browser are the browser.
        let tabs = (0..<5).map { Program(id: "\($0)", name: "Browser", cores: 0.5, bytes: 1) }
        XCTAssertEqual(
            AlertRules.behind(tabs + [program("Editor", 1.5)]),
            "Browser is using most of the processor. Stop it if you do not need it.")
        XCTAssertNil(AlertRules.behind([]))
    }

    func testOneProgramThatNeverStops() {
        var mac = Mac()
        let list = [program("node", 0.99), program("mds_stores", 1, stoppable: false)]
        mac.run(14 * 60, every: 60) { $0.cpu = 14; $0.programs = list }
        XCTAssertEqual(mac.titles, [])
        mac.run(5 * 3600, every: 60) { $0.cpu = 14; $0.programs = list }
        XCTAssertEqual(mac.titles, ["“node” is working hard"], "Only what the person can stop, and once")
        XCTAssertEqual(mac.said[0].key, "program:node")
        XCTAssertTrue(mac.said[0].text.contains("15 minutes"), mac.said[0].text)
        mac.run(60, every: 60) { $0.cpu = 3; $0.programs = [] }
        XCTAssertEqual(mac.over, ["program:node"])
        // The next day it may be said again, not before.
        mac.run(3600, every: 60) { $0.cpu = 14; $0.programs = list }
        XCTAssertEqual(mac.titles.count, 1)
    }

    func testManyShortProgramsAreNotOneThatNeverStops() {
        var mac = Mac()
        var number = 0
        mac.run(3600, every: 60) {
            number += 1
            $0.cpu = 40
            $0.programs = [Program(id: "\(number)", name: "swift-frontend", cores: 1, bytes: 1)]
        }
        XCTAssertEqual(mac.titles, [])
    }

    func testMutedProgramsStaySilent() {
        var mac = Mac(muted: ["program:node"])
        mac.run(3600, every: 60) { $0.cpu = 99; $0.programs = [self.program("node", 8)] }
        XCTAssertEqual(mac.titles, [])
    }

    // MARK: Memory and heat

    func testMemoryWaitsForAWarningAndNotForTheWorst() {
        var mac = Mac()
        let list = [program("Browser", 0.1, gigabytes: 9.14), program("Notes", 0.1, gigabytes: 0.3)]
        mac.run(120) { $0.pressure = .warning; $0.programs = list }
        XCTAssertEqual(mac.titles, [])
        mac.run(90) { $0.pressure = .warning; $0.programs = list }
        XCTAssertEqual(mac.titles, ["The memory is running low"])
        XCTAssertTrue(mac.said[0].text.hasPrefix("Browser uses the most, 9.1 GB."), mac.said[0].text)
        mac.run(15) { $0.pressure = .critical; $0.programs = list }
        XCTAssertEqual(mac.titles.last, "The memory is almost full")
        XCTAssertEqual(mac.said.last?.level, .urgent)
        // Going down and up inside the same episode adds nothing.
        mac.run(60) { $0.pressure = .warning; $0.programs = list }
        mac.run(60) { $0.pressure = .critical; $0.programs = list }
        XCTAssertEqual(mac.said.count, 2)
        mac.run(90) { $0.pressure = .normal }
        XCTAssertEqual(mac.over, ["memory"])
        var other = Mac()
        let small = [program("Dock", 0, gigabytes: 0.9, stoppable: false), program("Notes", 0, gigabytes: 0.2)]
        other.run(15) { $0.pressure = .critical; $0.programs = small }
        XCTAssertEqual(other.said.map(\.level), [.urgent], "At once")
        XCTAssertEqual(other.said[0].text, "Quit something now, or apps may stop answering.", "No name that does not help")
    }

    func testHeatFollowsTheLevelOfTheSystem() {
        var mac = Mac()
        mac.run(600) { $0.heat = .fair }
        mac.run(45) { $0.heat = .serious }
        XCTAssertEqual(mac.titles, [])
        mac.run(45) { $0.heat = .serious }
        XCTAssertEqual(mac.titles, ["Your Mac is hot"])
        mac.run(15) { $0.heat = .critical }
        XCTAssertEqual(mac.titles, ["Your Mac is hot", "Your Mac is too hot"])
        mac.run(60) { $0.heat = .fair }
        XCTAssertEqual(mac.over, [], "It has to stay cool for a while")
        mac.run(90) { $0.heat = .nominal }
        XCTAssertEqual(mac.over, ["heat"])
    }

    // MARK: Space

    func testSpaceHasTwoLevelsForEachSize() {
        XCTAssertEqual(AlertRules.Limit.low(2000 * GB), 20 * GB)
        XCTAssertEqual(AlertRules.Limit.low(120 * GB), 12 * GB)
        XCTAssertEqual(AlertRules.Limit.scarce(2000 * GB), 5 * GB)
        XCTAssertLessThan(AlertRules.Limit.scarce(120 * GB), 4 * GB)
        var mac = Mac()
        func disk(_ free: Double) -> (inout MacLook) -> Void {
            { $0.free = Int64(free * 1e9); $0.total = 500_000_000_000 }
        }
        mac.run(600, every: 60, disk(21))
        XCTAssertEqual(mac.titles, [])
        mac.run(7200, every: 60, disk(18.4))
        XCTAssertEqual(mac.titles, ["The disk is getting full"])
        XCTAssertEqual(mac.said[0].text, "18 GB free of 500 GB. Cleanup shows what can go.")
        mac.run(600, every: 60, disk(23))
        XCTAssertEqual(mac.over, [], "A little more space is the same episode")
        mac.run(600, every: 60, disk(3.21))
        XCTAssertEqual(mac.titles.last, "The disk is almost full")
        XCTAssertTrue(mac.said.last?.text.hasPrefix("Only 3.2 GB left.") == true)
        mac.run(600, every: 60, disk(60))
        XCTAssertEqual(mac.over, ["space"])
        mac.run(600, every: 60, disk(18))
        XCTAssertEqual(mac.said.count, 2, "It rests for days")
    }

    func testClosingTheAppDoesNotSayItAgain() throws {
        var mac = Mac()
        mac.run(120, every: 60) { $0.free = 4 * self.GB; $0.total = 500 * self.GB }
        XCTAssertEqual(mac.said.count, 1)
        let kept = try JSONDecoder().decode(AlertMemory.self, from: JSONEncoder().encode(mac.rules.memory))
        var again = Mac(memory: kept)
        again.run(7200, every: 60) { $0.free = 4 * self.GB; $0.total = 500 * self.GB }
        XCTAssertEqual(again.titles, [])
        again.run(120, every: 60) { $0.free = 90 * self.GB; $0.total = 500 * self.GB }
        XCTAssertEqual(again.over, ["space"])
        // Other subjects do not go on by themselves: their notes close, without good news of last week.
        var lost = Mac()
        lost.run(60) { $0.link = .lost }
        XCTAssertEqual(lost.titles, ["No internet"])
        let next = Mac(memory: lost.rules.memory)
        XCTAssertEqual(next.left, ["internet"])
        XCTAssertEqual(next.over, [])
        XCTAssertEqual(next.news, [])
    }

    // MARK: Silence

    func testNothingRightAfterOpening() {
        var rules = AlertRules()
        var look = MacLook(date: Date(), awake: 100)
        look.pressure = .critical
        look.heat = .critical
        look.programs = []
        XCTAssertEqual(rules.look(look), [])
        look.date += 45
        look.awake += 45
        XCTAssertEqual(rules.look(look), [])
        look.date += 30
        look.awake += 30
        XCTAssertEqual(rules.look(look).count, 2)
    }

    func testNothingRightAfterWaking() {
        var mac = Mac()
        let list = [program("Blender", 6)]
        mac.run(270) { $0.cpu = 99; $0.programs = list }
        mac.sleep(8 * 3600)
        mac.run(80) { $0.cpu = 99; $0.programs = list; $0.pressure = .critical; $0.link = .lost }
        XCTAssertEqual(mac.titles, [], "Everything works at the same time when a Mac wakes up")
        mac.run(240) { $0.cpu = 99; $0.programs = list; $0.link = .fine }
        XCTAssertEqual(mac.titles, [], "The minutes before the sleep do not count")
        mac.run(120) { $0.cpu = 99; $0.programs = list; $0.link = .fine }
        XCTAssertEqual(mac.titles, ["Your Mac is very busy"])
    }

    func testTheNightEndsWhatWasGoingOn() {
        var mac = Mac()
        mac.run(60) { $0.link = .lost }
        XCTAssertEqual(mac.titles, ["No internet"])
        mac.sleep(8 * 3600)
        mac.run(300) { $0.link = .fine }
        XCTAssertEqual(mac.left, ["internet"])
        XCTAssertEqual(mac.news, [], "Nobody wants to hear in the morning that it was away for 8 hours")
    }

    func testAClockThatChangesIsNotASleepingMac() {
        var mac = Mac()
        mac.date -= 3600
        mac.run(400) { $0.cpu = 99; $0.programs = [self.program("Blender", 6)] }
        XCTAssertEqual(mac.titles.count, 1)
    }

    // MARK: Connection

    func testInternetThatGoesAndComesBack() {
        var mac = Mac()
        mac.run(15) { $0.link = .lost }
        mac.run(60) { $0.link = .fine }
        XCTAssertEqual(mac.titles, [], "A blink is not an outage")
        mac.run(6 * 60) { $0.link = .lost }
        XCTAssertEqual(mac.titles, ["No internet"])
        XCTAssertTrue(mac.said[0].text.hasPrefix("Wi-Fi is connected, but nobody answers"))
        mac.run(30) { $0.link = .fine }
        XCTAssertEqual(mac.news.map(\.title), ["The internet is back"])
        XCTAssertEqual(mac.news.first?.text, "It was away for 6 minutes.")
        XCTAssertEqual(mac.news.first?.level, .info)
    }

    func testReasonsOfAnOutage() {
        var link = LinkLook.fine
        XCTAssertNil(AlertRules.trouble(link))
        link.way = .offline
        link.addressed = false
        XCTAssertTrue(AlertRules.trouble(link)?.text.contains("no address") == true)
        link.way = .requiresConnection
        XCTAssertEqual(AlertRules.trouble(link)?.title, "The network asks for a sign-in")
        link.way = .available
        link.answer = .signIn
        XCTAssertEqual(AlertRules.trouble(link)?.title, "The network asks for a sign-in")
        link.answer = .unknown
        XCTAssertNil(AlertRules.trouble(link), "What nobody knows is not a problem")
        link.linked = false
        link.way = .offline
        XCTAssertNil(AlertRules.trouble(link), "Without a network there is nothing to lose")
    }

    func testWiFiTurnedOffIsAChoice() {
        var mac = Mac()
        mac.run(600) { $0.link = .off }
        XCTAssertEqual(mac.titles, [])
        mac.run(60) { $0.link = .fine }
        mac.run(60) { $0.link = .lost }
        XCTAssertEqual(mac.titles, ["No internet"])
        mac.run(60) { $0.link = .off }
        XCTAssertEqual(mac.over, ["internet"])
        XCTAssertEqual(mac.news, [], "It did not come back")
    }

    func testAConnectionThatDropsAllTheTime() {
        var mac = Mac()
        for _ in 0..<4 {
            mac.run(15) { $0.link = .lost }
            mac.run(90) { $0.link = .fine }
        }
        XCTAssertEqual(mac.titles, ["The connection keeps dropping"])
        XCTAssertTrue(mac.said[0].text.contains("3 times"))
        mac.run(1200) { $0.link = .fine }
        XCTAssertEqual(mac.over, ["drops"])
    }

    func testTurningTheWiFiOffIsNotADrop() {
        var mac = Mac()
        for _ in 0..<4 {
            mac.run(15) { $0.link = .off }
            mac.run(90) { $0.link = .fine }
        }
        XCTAssertEqual(mac.titles, [], "The person did it, and not the router")
        // It joins the network again before it has an address.
        for _ in 0..<4 {
            mac.run(15) { $0.link = .off }
            mac.run(15) { $0.link = .lost }
            mac.run(90) { $0.link = .fine }
        }
        XCTAssertEqual(mac.titles, [])
    }

    func testWeakSignalAndSlowAnswers() {
        var mac = Mac()
        var weak = LinkLook.fine
        weak.signal = -88
        mac.run(150) { $0.link = weak }
        XCTAssertEqual(mac.titles, [])
        mac.run(60) { $0.link = weak }
        XCTAssertEqual(mac.titles, ["The Wi-Fi is very weak here"])
        weak.signal = -82
        mac.run(600) { $0.link = weak }
        XCTAssertEqual(mac.over, [])
        weak.signal = -60
        mac.run(150) { $0.link = weak }
        XCTAssertEqual(mac.over, ["quality"])
        var slow = LinkLook.fine
        slow.delay = 1.84
        var other = Mac()
        other.run(240) { $0.link = slow }
        XCTAssertEqual(other.titles, ["The internet is very slow"])
        XCTAssertTrue(other.said[0].text.contains("1.8 s"))
    }

    func testVPNThatDrops() {
        var mac = Mac()
        var with = LinkLook.fine
        with.tunnels = ["Work VPN"]
        mac.run(30) { $0.link = with }
        mac.run(120) { $0.link = .fine }
        XCTAssertEqual(mac.titles, [], "It was not on for long")
        mac.run(300) { $0.link = with }
        XCTAssertFalse(mac.rules.waitsForTunnel)
        mac.run(15) { $0.link = .fine }
        XCTAssertTrue(mac.rules.waitsForTunnel)
        mac.run(60) { $0.link = with }
        XCTAssertFalse(mac.rules.waitsForTunnel)
        XCTAssertEqual(mac.titles, [], "It connected again by itself")
        mac.run(60) { $0.link = .fine }
        XCTAssertEqual(mac.titles, ["“Work VPN” is off"])
        mac.run(60) { $0.link = with }
        XCTAssertEqual(mac.over, ["vpn:Work VPN"])
        // The whole internet went away: one alert is enough.
        var other = Mac()
        other.run(300) { $0.link = with }
        other.run(300) { $0.link = .lost }
        XCTAssertEqual(other.titles, ["No internet"])
        // Every VPN closes when the Mac sleeps.
        var third = Mac()
        third.run(300) { $0.link = with }
        third.sleep(3600)
        third.run(600) { $0.link = .fine }
        XCTAssertEqual(third.titles, [])
    }

    // MARK: Connections of the programs

    private func wire(_ port: Int, _ host: String, open: Bool = true, again: Int = 0, delay: Double = 0.04, heard: UInt32 = 1) -> Wire {
        Wire(id: "\(port)-\(host)", host: host, open: open, again: again, delay: delay, heard: heard)
    }

    func testSilenceIsLearnedFromTheProgramsOfTheMac() {
        var watch = WireWatch()
        let idle = [wire(1, "17.0.0.1"), wire(2, "151.101.1.1"), wire(3, "192.168.0.9", again: 4)]
        XCTAssertEqual(watch.look(idle, awake: 0), .init())
        XCTAssertEqual(watch.look(idle, awake: 15).silence, 0, "Nobody asks, so nobody is missing")
        XCTAssertEqual(watch.look(idle, awake: 15).deaf, 0, "A printer that is off is not the internet")
        var asking = idle + [wire(4, "140.82.1.1", open: false, again: 3, delay: 0)]
        asking[0] = wire(1, "17.0.0.1", again: 2)
        XCTAssertEqual(watch.look(asking, awake: 30).silence, 0)
        let later = watch.look(asking, awake: 50)
        XCTAssertEqual(later.silence, 20)
        XCTAssertEqual(later.deaf, 2)
        XCTAssertEqual(watch.look(idle, awake: 70).silence, 40, "Giving up is not an answer")
        var back = idle
        back[0] = wire(1, "17.0.0.1", heard: 2)
        let answered = watch.look(back, awake: 80)
        XCTAssertEqual(answered.heard, 1)
        XCTAssertEqual(answered.silence, 0)
        _ = watch.look(asking, awake: 90)
        watch.answered()
        XCTAssertEqual(watch.look(back, awake: 95).silence, 0)
    }

    func testADeadServerDoesNotMakeBrisaAskAllNight() {
        var doubt = Doubt()
        var voices = WireWatch.Voices()
        XCTAssertFalse(doubt.grows(voices, awake: 0))
        voices.deaf = 1
        voices.silence = 20
        XCTAssertTrue(doubt.grows(voices, awake: 20))
        XCTAssertFalse(doubt.asks(voices, awake: 20), "One server alone needs more time")
        voices.heard = 1
        XCTAssertFalse(doubt.grows(voices, awake: 20), "Somebody else answers")
        voices.heard = 0
        voices.deaf = 2
        XCTAssertTrue(doubt.asks(voices, awake: 20))
        var count = 0
        voices.silence = 60
        for second in stride(from: 20.0, to: 8 * 3600, by: 15) where doubt.asks(voices, awake: second) {
            doubt.heard(.yes, awake: second)
            count += 1
        }
        XCTAssertLessThan(count, 36, "About four times an hour in the worst case")
        // A real outage is followed closely, to know when it ends.
        doubt.forget()
        doubt.heard(.none, awake: 0)
        XCTAssertFalse(doubt.asks(voices, awake: 30))
        XCTAssertTrue(doubt.asks(voices, awake: 45))
        voices.silence = 100
        XCTAssertFalse(Doubt.proves(voices))
        voices.deaf = 3
        XCTAssertTrue(Doubt.proves(voices))
    }

    func testOneSlowServerIsNotASlowConnection() {
        var watch = WireWatch()
        func list(_ delays: [Double], _ heard: UInt32) -> [Wire] {
            delays.enumerated().map { wire($0.offset, "8.8.4.\($0.offset)", delay: $0.element, heard: heard) }
        }
        _ = watch.look(list([3, 3], 1), awake: 0)
        XCTAssertNil(watch.look(list([3, 3], 2), awake: 15).delay)
        XCTAssertEqual(watch.look(list([3, 0.04, 0.05], 3), awake: 30).delay, 0.05)
        XCTAssertEqual(watch.look(list([3, 1.5, 1.2, 0.05], 4), awake: 45).delay, 1.5)
        XCTAssertNil(watch.look(list([3, 1.5, 1.2, 0.05], 4), awake: 60).delay, "Connections at rest keep an old number")
    }

    /// What Apple sends today: 385 bytes of headers and 69 of page.
    private let apple = "HTTP/1.1 200 OK\r\ncontent-length: 69\r\ncache-control: max-age=31536000\r\ncontent-type: text/html\r\n"
        + "via: http/1.1 edge-fx-044.ts.apple.com (acdn/29.17865)\r\nx-cache: hit-fresh\r\naccess-control-allow-origin: *\r\n"
        + "connection: close\r\n\r\n<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>\n"

    func testTheTestPageOfApple() {
        func said(_ text: String, whole: Bool = true) -> LinkAnswer? { TestPage.answer(Data(text.utf8), whole: whole) }
        XCTAssertEqual(said(apple), .yes)
        // Cut anywhere, it is never the sign-in of a hotel.
        for length in 0..<apple.utf8.count {
            let part = Data(apple.utf8.prefix(length))
            let answer = TestPage.answer(part, whole: false)
            XCTAssertTrue(answer == nil || answer == .yes, "\(length) bytes say \(String(describing: answer))")
            XCTAssertNotEqual(TestPage.answer(part, whole: true), .signIn, "\(length) bytes, and then it closed")
            XCTAssertNotEqual(TestPage.broken(part), .signIn, "\(length) bytes, and then it broke")
        }
        XCTAssertEqual(TestPage.broken(Data()), .none, "Nobody was there")
        XCTAssertEqual(said("HTTP/1.1 302 Found\r\nLocation: http://hotel.example/login\r\n\r\n"), .signIn)
        XCTAssertEqual(said("HTTP/1.1 307 Temporary Redirect\r\nLocation: /in\r\n\r\n", whole: false), .signIn)
        // The page of the hotel in its place, with a size, without one, and too long to read.
        XCTAssertEqual(said("HTTP/1.1 200 OK\r\nContent-Length: 7\r\n\r\nWelcome", whole: false), .signIn)
        XCTAssertNil(said("HTTP/1.1 200 OK\r\n\r\nWelcome", whole: false), "More may come")
        XCTAssertEqual(said("HTTP/1.1 200 OK\r\n\r\nWelcome"), .signIn)
        XCTAssertEqual(said("HTTP/1.1 200 OK\r\n\r\n" + String(repeating: "Welcome ", count: 3000), whole: false), .signIn)
        XCTAssertEqual(said("HTTP/1.1 200 OK\r\nContent-Length: 900\r\n\r\nWel"), .unknown, "Cut in the middle")
        // Errors on the way, and what is not this protocol.
        for text in ["HTTP/1.1 503 Service Unavailable\r\n\r\nBusy", "HTTP/1.1 404 Not Found\r\n\r\n", "HTTP/1.1 200 OK\r\n\r\n", "SSH-2.0\r\n", ""] {
            XCTAssertEqual(said(text), .unknown, text)
        }
        XCTAssertTrue(TestPage.request.hasSuffix("\r\n\r\n"))
        var doubt = Doubt()
        doubt.heard(.unknown, awake: 0)
        XCTAssertEqual(doubt.pause, 300, "An error that stays is not asked all night")
    }

    // MARK: List and file

    func testListRepeatsNothingAndHasALimit() {
        var log = AlertLog()
        let now = Date()
        func note(_ index: Int, _ date: Date, _ kind: AlertKind = .threat, key: String? = nil) -> AlertNote {
            AlertNote(kind: kind, level: .warning, title: "Alert \(index)", text: "", date: date, key: key)
        }
        XCTAssertTrue(log.add(note(0, now)))
        XCTAssertFalse(log.add(note(0, now + 60)), "The same thing twice is one alert")
        XCTAssertTrue(log.add(note(0, now + 7 * 3600)))
        for index in 1...100 { log.add(note(index, now + 8 * 3600)) }
        XCTAssertEqual(log.notes.count, AlertLog.limit)
        XCTAssertEqual(log.notes.first?.title, "Alert 100")
        XCTAssertEqual(log.unread, AlertLog.limit)
        log.read(log.notes[3].id)
        XCTAssertEqual(log.unread, AlertLog.limit - 1)
        log.remove(log.notes[0].id)
        XCTAssertEqual(log.notes.first?.title, "Alert 99")
        log.readAll()
        XCTAssertEqual(log.unread, 0)
        log.clear()
        XCTAssertEqual(log.notes, [])
        // What is over does not call for attention.
        log.add(note(1, now, .space, key: "space"))
        XCTAssertNil(log.end("heat", at: now))
        XCTAssertNotNil(log.end("space", at: now + 60))
        XCTAssertEqual(log.unread, 0)
        XCTAssertEqual(log.notes[0].ended, now + 60)
        log.add(note(2, now, key: "heat"))
        XCTAssertEqual(log.end("heat", at: nil)?.ended, now, "Nobody knows when")
        log.memory.told = ["heat": .init(date: now, level: .urgent, open: false), "space": .init(date: now, level: .warning, open: true)]
        log.trim(now + 31 * 86400)
        XCTAssertEqual(log.notes, [])
        XCTAssertEqual(Set(log.memory.told.keys), ["space"], "What still goes on is remembered")
    }

    /// "Getting full", then "almost full", and then there is space again: nothing of it may stay unread.
    func testWhatGotWorseEndsCompletely() {
        var mac = Mac()
        var log = AlertLog()
        func keep() {
            for fact in mac.said {
                log.add(AlertNote(kind: fact.kind, level: fact.level, title: fact.title, text: fact.text, date: mac.date, key: fact.key))
            }
            for key in mac.over { log.end(key, at: mac.date) }
            mac.said = []
            mac.over = []
        }
        mac.run(120, every: 60) { $0.free = 18 * self.GB; $0.total = 500 * self.GB }
        keep()
        log.add(AlertNote(kind: .heat, level: .warning, title: "Your Mac is hot", text: "", date: mac.date, key: "heat"))
        mac.run(120, every: 60) { $0.free = 3 * self.GB; $0.total = 500 * self.GB }
        keep()
        XCTAssertEqual(log.notes.filter { $0.key == "space" }.map(\.title), ["The disk is almost full", "The disk is getting full"])
        XCTAssertEqual(log.unread, 3)
        mac.run(180, every: 60) { $0.free = 90 * self.GB; $0.total = 500 * self.GB }
        keep()
        XCTAssertEqual(log.notes.filter { $0.key == "space" }.map(\.ended), [mac.date, mac.date])
        XCTAssertEqual(log.notes.filter { !$0.read }.map(\.key), ["heat"], "Another subject stays open")
        XCTAssertNil(log.end("space", at: mac.date), "Once")
    }

    func testFileIsPrivateAndABrokenOneStartsAgain() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = AlertFile(folder.appendingPathComponent("Brisa/alerts.json"))
        XCTAssertEqual(file.load(), AlertLog())
        var log = AlertLog()
        log.add(AlertNote(kind: .threat, level: .urgent, title: "A", text: "B"))
        log.mute("program:node", name: "node")
        XCTAssertTrue(file.save(log))
        XCTAssertTrue(file.save(log))
        XCTAssertEqual(file.load().muted, ["program:node": "node"])
        XCTAssertEqual(file.load().notes.map(\.title), ["A"])
        let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        try Data("{".utf8).write(to: file.url)
        XCTAssertEqual(file.load(), AlertLog())
    }

    func testWords() {
        XCTAssertEqual(Words.time(20), "less than a minute")
        XCTAssertEqual(Words.time(62), "1 minute")
        XCTAssertEqual(Words.time(3600), "60 minutes")
        XCTAssertEqual(Words.time(7300), "2 hours")
        XCTAssertEqual(Words.size(999_000_000), "999 MB")
        XCTAssertEqual(Words.size(1_250_000_000), "1.3 GB")
        XCTAssertEqual(Words.size(494_384_795_648), "494 GB")
        XCTAssertEqual(Words.size(2_000_000_000_000), "2 TB")
        XCTAssertEqual(Words.size(0), "0 MB")
        for kind in AlertKind.allCases { XCTAssertFalse(kind.group.title.isEmpty) }
    }
}

extension LinkLook {
    fileprivate static var fine: LinkLook {
        var link = LinkLook()
        link.linked = true
        link.title = "Wi-Fi"
        link.way = .available
        link.signal = -55
        return link
    }
    fileprivate static var lost: LinkLook {
        var link = fine
        link.answer = .none
        return link
    }
    fileprivate static var off: LinkLook {
        var link = LinkLook()
        link.way = .offline
        return link
    }
}
