import AppKit
import BrisaCore
import XCTest

/// What Brisa says about the list, and when it calls the person. The changes are made on copies of the files.
@MainActor
final class BlockTests: XCTestCase {
    /// Answers what the test says, and remembers what was asked.
    private actor Fake: BlockProbing {
        var facts = BlockFacts()
        var asked = 0
        func set(_ facts: BlockFacts) { self.facts = facts }
        func places(_ sites: [String]) async -> [String] { ["203.0."] }
        func flows() async -> [Flow] { [] }
        func facts(_ list: BlockList, _ plan: BlockPlan) async -> BlockFacts {
            asked += 1
            return facts
        }
    }

    private var home = ""
    private var plan: BlockPlan { BlockPlan(hosts: home + "/hosts", rules: home + "/rules", daemon: home + "/item.plist", live: false) }
    private var store: UserDefaults!
    private let suite = "org.brisa.tests.block"

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: false)
        try "127.0.0.1 localhost\n".write(toFile: home + "/hosts", atomically: true, encoding: .utf8)
        store = UserDefaults(suiteName: suite)
        store.removePersistentDomain(forName: suite)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(atPath: home)
        store.removePersistentDomain(forName: suite)
    }

    private func good(_ sites: [String]) -> BlockFacts {
        var facts = BlockFacts()
        facts.named = Set(sites)
        facts.routed = Set(sites)
        facts.covered = Set(sites)
        return facts
    }

    func testTheStateComesFromTheTestAndNotFromTheWish() async throws {
        let probe = Fake()
        let blocker = Blocker(plan: plan, probe: probe, store: store)
        await probe.set(BlockFacts())
        _ = await blocker.block("youtube.com")
        XCTAssertEqual(blocker.current.sites, ["youtube.com"])
        XCTAssertEqual(blocker.report?.states["youtube.com"], .open, "It was written, and it still opens")
        XCTAssertEqual(blocker.report?.advice?.action, .apply)
        await probe.set(good(["youtube.com"]))
        await blocker.repair()
        XCTAssertEqual(blocker.report?.states["youtube.com"], .blocked)
        XCTAssertNil(blocker.report?.advice)
        XCTAssertNotNil(blocker.checked)
    }

    func testAlarmOnlyWhenWhatWorkedStops() async throws {
        let probe = Fake()
        let blocker = Blocker(plan: plan, probe: probe, store: store)
        var alarms = [String]()
        blocker.alarm = { title, _ in alarms.append(title) }
        // It never worked: the screen says it, and nobody is called.
        _ = await blocker.block("example.com")
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(alarms, [])
        await probe.set(good(["example.com"]))
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(alarms, [])
        await probe.set(BlockFacts())
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(alarms, ["example.com opens again"])
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(alarms.count, 1, "Once is enough")
        // Taking it out is what the person wanted.
        await probe.set(good(["example.com"]))
        await blocker.check()
        await blocker.unblock(["example.com"])
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(alarms.count, 1)
    }

    func testAnEntryThatIsOverIsNotAnAlarm() async throws {
        let probe = Fake()
        let blocker = Blocker(plan: plan, probe: probe, store: store)
        var alarms = 0
        blocker.alarm = { _, _ in alarms += 1 }
        await probe.set(good(["example.com", "youtube.com"]))
        _ = await blocker.block("youtube.com")
        _ = await blocker.block("example.com", for: .hour)
        let end = try XCTUnwrap(blocker.current.ends["example.com"])
        XCTAssertEqual(end.timeIntervalSinceNow, 3600, accuracy: 20)
        // The list as it is an hour later.
        let list = try String(contentsOfFile: plan.folder + "/list", encoding: .utf8)
        try list.replacingOccurrences(of: String(Int(end.timeIntervalSince1970)), with: "1000000000")
            .write(toFile: plan.folder + "/list", atomically: true, encoding: .utf8)
        await probe.set(good(["youtube.com"]))
        await blocker.patrol(pause: .zero)
        XCTAssertEqual(blocker.current.entries, ["youtube.com"])
        XCTAssertEqual(blocker.report?.holds, true)
        XCTAssertEqual(alarms, 0)
    }

    func testListOfTheFirstVersionAsksToBeStronger() async throws {
        try "127.0.0.1 localhost\n# Brisa blocked sites, begin\n# site youtube.com\n0.0.0.0 youtube.com\n:: youtube.com\n# Brisa blocked sites, end\n"
            .write(toFile: home + "/hosts", atomically: true, encoding: .utf8)
        let blocker = Blocker(plan: plan, store: store)
        XCTAssertEqual(blocker.current.sites, ["youtube.com"])
        await blocker.check()
        XCTAssertEqual(blocker.report?.advice?.button, "Strengthen")
        await blocker.repair()
        XCTAssertNil(blocker.report?.advice)
        XCTAssertTrue(plan.named().contains("studio.youtube.com"))
        await blocker.unblock(["youtube.com"])
        XCTAssertEqual(try String(contentsOfFile: home + "/hosts", encoding: .utf8), "127.0.0.1 localhost\n")
    }

    func testAFailureSaysWhatHappened() async throws {
        try "127.0.0.1 localhost\n# Brisa blocked sites, begin\n0.0.0.0 a.com\n".write(toFile: home + "/hosts", atomically: true, encoding: .utf8)
        let blocker = Blocker(plan: plan, store: store)
        _ = await blocker.block("example.com")
        XCTAssertEqual(blocker.problem, "The file of hosts was edited by hand.")
        XCTAssertEqual(blocker.report?.states["example.com"], .open)
        XCTAssertEqual(
            Blocker.reason("warning\n0:512: execution error: The firewall of macOS refused the list. (4)\n"),
            "The firewall of macOS refused the list.")
        XCTAssertFalse(Blocker.reason("").isEmpty)
    }

    /// What could not be taken out is told until it is, and one click tries again.
    func testWhatStaysAfterUnblockingIsTold() async throws {
        let blocker = Blocker(plan: plan, store: store)
        _ = await blocker.block("example.com")
        let whole = try String(contentsOfFile: home + "/hosts", encoding: .utf8)
        try whole.replacingOccurrences(of: "# Brisa blocked sites, end\n", with: "").write(toFile: home + "/hosts", atomically: true, encoding: .utf8)
        await blocker.unblock(["example.com"])
        XCTAssertTrue(blocker.current.isEmpty)
        XCTAssertEqual(blocker.problem, "The file of hosts was edited by hand.")
        XCTAssertFalse(blocker.unfinished, "It has just been asked")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: plan.folder + "/list")
        await blocker.check()
        XCTAssertTrue(blocker.unfinished)
        try whole.write(toFile: home + "/hosts", atomically: true, encoding: .utf8)
        await blocker.repair()
        XCTAssertNil(blocker.problem)
        XCTAssertFalse(blocker.unfinished)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home), ["hosts"])
        XCTAssertEqual(try String(contentsOfFile: home + "/hosts", encoding: .utf8), "127.0.0.1 localhost\n")
    }

    /// Only reads and tries. On a Mac where nothing is blocked, everything has to say that it is open.
    func testTheRealTestSeesAnOpenSite() async throws {
        let probe = BlockProbe()
        guard !(await probe.places(["example.com"])).isEmpty else { throw XCTSkip("Without internet") }
        try XCTSkipIf(BlockPlan.system.current().sites.contains("example.com"))
        let facts = await probe.facts(BlockList(sites: ["example.com"]), plan)
        XCTAssertTrue(facts.reached.contains("example.com"))
        XCTAssertFalse(facts.named.contains("example.com"))
        XCTAssertFalse(facts.routed.contains("example.com"))
        XCTAssertEqual(BlockReport(BlockList(sites: ["example.com"]), facts).states["example.com"], .open)
    }

    /// The whole way of the app on a disposable machine, where the administrator says yes without a window: Safari open with
    /// the site, the block, what is said about Safari, Safari again and everything out.
    func testTheWholeWayWithSafariOpen() async throws {
        guard ProcessInfo.processInfo.environment["BRISA_REAL"] != nil else { throw XCTSkip("Only in the validation") }
        let hosts = try String(contentsOfFile: "/etc/hosts", encoding: .utf8)
        func open(_ address: String) async throws {
            _ = await Command.run("/usr/bin/open", ["-a", "Safari", address])
            try await Task.sleep(for: .seconds(14))
        }
        try await open("https://www.youtube.com/")
        let blocker = Blocker(store: store)
        let began = Date()
        let done = await blocker.block("youtube.com")
        print("BLOCK took \(Date().timeIntervalSince(began)) s:", blocker.problem ?? "no problem", blocker.report?.advice?.title ?? "no advice")
        XCTAssertTrue(done)
        XCTAssertNil(blocker.problem)
        XCTAssertEqual(blocker.report?.states["youtube.com"], .blocked)
        // Whether Safari still has something depends on how it was connected. If it does, the way out has to work.
        if let advice = blocker.report?.advice {
            XCTAssertEqual(advice.button, "Reopen Safari")
            guard case .reopen(let browsers) = advice.action else { return XCTFail("\(advice)") }
            let first = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.processIdentifier
            await blocker.reopen(browsers)
            XCTAssertNil(blocker.problem)
            XCTAssertNil(blocker.report?.advice)
            let second = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first?.processIdentifier
            XCTAssertNotNil(second)
            XCTAssertNotEqual(first, second)
        }
        try await open("https://www.youtube.com/feed/trending")
        let again = Date()
        await blocker.check()
        print("CHECK took \(Date().timeIntervalSince(again)) s")
        XCTAssertEqual(blocker.report?.holds, true)
        await blocker.unblock(["youtube.com"])
        XCTAssertNil(blocker.problem)
        XCTAssertEqual(try String(contentsOfFile: "/etc/hosts", encoding: .utf8), hosts)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BlockPlan.system.folder))
        _ = await Command.run("/usr/bin/osascript", ["-e", "quit app \"Safari\""])
    }

    /// The validation blocks a site and an address on a disposable machine and then asks the app what it sees.
    func testTheRealTestSeesTheRealBlock() async throws {
        guard ProcessInfo.processInfo.environment["BRISA_BLOCKED"] != nil else { throw XCTSkip("Only in the validation") }
        let blocker = Blocker(store: store)
        XCTAssertEqual(blocker.current, BlockList(sites: ["youtube.com"], addresses: ["1.1.1.1", "2001:db8::/32"]))
        let facts = await BlockProbe().facts(blocker.current, .system)
        XCTAssertEqual(facts.named, ["youtube.com"])
        XCTAssertEqual(facts.routed, ["youtube.com"])
        XCTAssertTrue(facts.covered.contains("youtube.com"))
        XCTAssertEqual(facts.automatic, .ours)
        XCTAssertEqual(facts.reached, [])
        XCTAssertTrue(facts.loaded && facts.kept && !facts.old)
        await blocker.check()
        XCTAssertEqual(blocker.report?.holds, true)
        XCTAssertNil(blocker.report?.advice)
    }
}
