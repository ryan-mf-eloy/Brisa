import XCTest

@testable import BrisaCore

/// The script that the administrator runs, on copies of the files and with false programs of the system that keep what
/// they are told. The real ones are used by the validation.
final class BlockPlanTests: XCTestCase {
    private var f: Fixture!
    private var home: String { f.home }

    override func setUpWithError() throws { f = try Fixture() }
    override func tearDown() { f.clean() }

    private func read(_ name: String) -> String { f.fm.contents(atPath: home + "/" + name).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    private func write(_ text: String, _ name: String) throws { try text.write(toFile: home + "/" + name, atomically: true, encoding: .utf8) }
    private func exists(_ name: String) -> Bool { f.fm.fileExists(atPath: home + "/" + name) }

    @discardableResult private func shell(_ arguments: [String]) throws -> (status: Int32, error: String) {
        let shell = Process()
        let pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = arguments
        shell.standardError = pipe
        try shell.run()
        let error = pipe.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        return (shell.terminationStatus, String(decoding: error, as: UTF8.self))
    }

    /// A Mac with networks in two locations, some with a proxy. The state of the false programs is one file.
    private func mac(_ services: String? = nil) throws -> BlockPlan {
        guard f.fm.isExecutableFile(atPath: "/usr/bin/python3") else { throw XCTSkip("Needs python3") }
        try f.fm.createDirectory(atPath: home + "/bin", withIntermediateDirectories: true)
        try write(Self.tools.replacingOccurrences(of: "HOME", with: home), "bin/tool")
        try f.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home + "/bin/tool")
        for name in ["scutil", "networksetup", "pfctl", "launchctl", "dscacheutil", "killall", "nettop", "sysctl", "install", "date", "sleep"] {
            try f.fm.createSymbolicLink(atPath: home + "/bin/" + name, withDestinationPath: "tool")
        }
        try write(services ?? Self.networks, "prefs.json")
        try write("##\n127.0.0.1\tlocalhost\n10.0.0.5 printer # mine", "hosts")
        return BlockPlan(
            hosts: home + "/hosts", rules: home + "/rules", daemon: home + "/item.plist", folder: home + "/tools/brisa", live: true,
            path: home + "/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    }
    private func json(_ name: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(read(name).utf8)) as? NSDictionary)
    }
    private func proxies(_ id: String) throws -> [String: Any]? {
        ((try json("prefs.json")["NetworkServices"] as? [String: Any])?[id] as? [String: Any])?["Proxies"] as? [String: Any]
    }

    static let networks = #"""
        {"CurrentSet": "/Sets/HOME-0",
         "Sets": {"HOME-0": {"UserDefinedName": "Automatic", "Network": {"Service": {"AAAA-1": {}, "BBBB-2": {}, "CCCC-3": {}, "DDDD-4": {}, "EEEE-5": {}}}}},
         "NetworkServices": {
         "AAAA-1": {"UserDefinedName": "Wi-Fi", "Proxies": {"ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1}},
         "BBBB-2": {"UserDefinedName": "USB \"10/100\" $(id)", "Proxies": {"FTPPassive": 1, "ProxyAutoConfigEnable": 0, "ProxyAutoConfigURLString": "http://old.example/a.pac?x=*&y=1"}},
         "CCCC-3": {"UserDefinedName": "Work", "Proxies": {"HTTPSEnable": 1, "HTTPSProxy": "proxy.example", "HTTPSPort": 8080}},
         "DDDD-4": {"UserDefinedName": "Bare"}}}
        """#

    /// The same names in two places, as macOS makes them. The first one of each pair is at home.
    static let places = #"""
        {"CurrentSet": "/Sets/HOME-0",
         "Sets": {"HOME-0": {"UserDefinedName": "Automatic", "Network": {"Service": {"AAAA-1": {}, "BBBB-2": {}}}},
                  "WORK-0": {"UserDefinedName": "Work", "Network": {"Service": {"AAAA-9": {}, "BBBB-9": {}}}}},
         "NetworkServices": {
         "AAAA-1": {"UserDefinedName": "Wi-Fi", "Proxies": {"ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1}},
         "BBBB-2": {"UserDefinedName": "Ethernet"},
         "AAAA-9": {"UserDefinedName": "Wi-Fi", "Proxies": {"FTPPassive": 1, "ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "http://pac.corp.example/wpad.dat"}},
         "BBBB-9": {"UserDefinedName": "Ethernet", "Proxies": {"FTPPassive": 1}}}}
        """#
    /// As the person does in System Settings while something is blocked.
    private func change(_ work: (inout [String: Any]) throws -> Void) throws {
        var all = try XCTUnwrap(try json("prefs.json") as? [String: Any])
        try work(&all)
        try JSONSerialization.data(withJSONObject: all).write(to: URL(fileURLWithPath: home + "/prefs.json"))
    }
    private func go(to set: String) throws { try change { $0["CurrentSet"] = "/Sets/" + set } }
    private func services() throws -> NSDictionary { try XCTUnwrap(try json("prefs.json")["NetworkServices"] as? NSDictionary) }
    private func isOurs(_ id: String) throws -> Bool {
        (try proxies(id)?["ProxyAutoConfigURLString"] as? String).flatMap(BlockPlan.zones(ofAutomaticFile:)) != nil
    }
    /// How many times something was written in the settings of the networks.
    private var writes: Int { read("log").components(separatedBy: "\n").count { $0.hasPrefix("networksetup") || $0 == "commit" } }
    private static let long = (0..<400).map { "site-number-\($0).example.org" }.sorted()

    // MARK: Every layer

    func testEveryLayerGoesInAndComesOutExactly() throws {
        let plan = try mac()
        let prefs = try json("prefs.json")
        let hosts = read("hosts")
        let list = BlockList(sites: ["example.com", "youtube.com"], addresses: ["198.51.100.0/24", "2001:db8::1"])
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        XCTAssertEqual(plan.current(), list)
        // Names.
        XCTAssertTrue(read("hosts").hasPrefix(hosts + "\n"))
        XCTAssertTrue(plan.named().isSuperset(of: ["example.com", "www.example.com", "youtu.be", "studio.youtube.com"]))
        XCTAssertTrue(read("hosts").contains("\n0.0.0.0 www.example.com\n:: www.example.com\n"))
        // The automatic file, only in the networks without a proxy.
        let zones = Set(BlockList.zones("youtube.com") + ["example.com"])
        for id in ["AAAA-1", "BBBB-2", "DDDD-4"] {
            let now = try XCTUnwrap(proxies(id), id)
            XCTAssertEqual(now["ProxyAutoConfigEnable"] as? Int, 1, id)
            XCTAssertEqual(BlockPlan.zones(ofAutomaticFile: now["ProxyAutoConfigURLString"] as? String ?? ""), zones, id)
        }
        XCTAssertNil(try proxies("CCCC-3")?["ProxyAutoConfigURLString"], "Who has a proxy keeps it")
        // The domains for Safari.
        let store = try json("store.json")
        let domains = store.allValues.compactMap { ($0 as? [String: Any])?["SupplementalMatchDomains"] as? [String] }.joined()
        XCTAssertEqual(Set(domains), zones)
        // The firewall.
        XCTAssertTrue(read("rules").contains("block drop quick from any to 198.51.100.0/24\nblock drop quick from 198.51.100.0/24 to any\n"))
        XCTAssertTrue(plan.isLoaded(session: "SESSION"))
        XCTAssertFalse(plan.isLoaded(session: "ANOTHER"))
        XCTAssertFalse(plan.isLoaded(session: ""))
        XCTAssertEqual(try json("pf.json")["tokens"] as? [String], ["1001"])
        XCTAssertTrue(read("log").contains("launchctl bootstrap system"))

        // Twice is the same as once, and the first settings are not forgotten.
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        XCTAssertEqual(plan.current(), list)
        XCTAssertEqual(try json("pf.json")["tokens"] as? [String], ["1001"], "One reference is enough")

        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertTrue(plan.current().isEmpty)
        XCTAssertEqual(try json("prefs.json"), prefs)
        XCTAssertEqual(read("hosts"), hosts)
        XCTAssertEqual(try json("store.json"), [:])
        XCTAssertEqual(try json("pf.json")["tokens"] as? [String], [])
        XCTAssertEqual(try json("pf.json")["anchors"] as? [String: String], [:])
        for name in ["rules", "item.plist", "tools", "hosts.before-brisa"] { XCTAssertFalse(exists(name), name) }
        XCTAssertTrue(read("log").hasSuffix("launchctl bootout system/org.brisa.blocker\n"), "It is also what ends the program")
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: home).filter { $0.hasPrefix("hosts") }, ["hosts"])
    }

    func testAfterARestartAndWithANewNetwork() throws {
        let plan = try mac()
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"], addresses: ["1.1.1.1"]))]).status, 0)
        // macOS forgets the domains and the firewall. A new adapter appears, and the person turned one file off.
        try write("{}", "store.json")
        try write(#"{"tokens": [], "anchors": {}}"#, "pf.json")
        try change { all in
            var services = try XCTUnwrap(all["NetworkServices"] as? [String: [String: Any]])
            services["EEEE-5"] = ["UserDefinedName": "New"]
            var wifi = try XCTUnwrap(services["AAAA-1"]?["Proxies"] as? [String: Any])
            wifi["ProxyAutoConfigEnable"] = 0
            services["AAAA-1"]?["Proxies"] = wifi
            all["NetworkServices"] = services
        }

        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertEqual(try json("store.json").count, 1)
        XCTAssertNotNil((try json("pf.json")["anchors"] as? [String: String])?[BlockPlan.anchor])
        XCTAssertEqual(try proxies("EEEE-5")?["ProxyAutoConfigEnable"] as? Int, 1)
        XCTAssertEqual(try proxies("AAAA-1")?["ProxyAutoConfigEnable"] as? Int, 0, "Only the person turns it on again")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"]))]).status, 0)
        XCTAssertEqual(try proxies("AAAA-1")?["ProxyAutoConfigEnable"] as? Int, 1)
        XCTAssertFalse(exists("rules"))
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertNil(try proxies("EEEE-5"))
        XCTAssertNil(try proxies("AAAA-1")?["ProxyAutoConfigURLString"])
    }

    // MARK: Two locations

    /// The settings of a company in another location are never touched, wherever the Mac is, and everything comes back.
    func testNetworksWithTheSameNameInTwoLocations() throws {
        let ways = [("WORK-0", "WORK-0"), ("HOME-0", "WORK-0"), ("WORK-0", "HOME-0")]
        for sites in [["example.com"], Self.long] {
            for (first, last) in sites.count == 1 ? ways : Array(ways.suffix(1)) {
                let tag = "\(sites.count) sites, from \(first) to \(last)"
                for name in ["bin", "tools", "log", "store.json", "pf.json"] { try? f.fm.removeItem(atPath: home + "/" + name) }
                let plan = try mac(Self.places)
                let before = try services()
                try go(to: first)
                XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: sites))]).status, 0, tag)
                func untouched() throws {
                    XCTAssertEqual(try proxies("AAAA-9")?["ProxyAutoConfigURLString"] as? String, "http://pac.corp.example/wpad.dat", tag)
                }
                try untouched()
                // Here, now. A short list also reaches the other location at once.
                XCTAssertTrue(try isOurs(first == "HOME-0" ? "AAAA-1" : "BBBB-9"), tag)
                XCTAssertTrue(try isOurs(first == "HOME-0" ? "BBBB-2" : "BBBB-9"), tag)
                if sites.count == 1 { for id in ["AAAA-1", "BBBB-2", "BBBB-9"] { XCTAssertTrue(try isOurs(id), tag + id) } }
                // The item runs when the location changes, and once more, because it follows the file it writes.
                try go(to: last)
                XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0, tag)
                XCTAssertTrue(try isOurs(last == "HOME-0" ? "AAAA-1" : "BBBB-9"), tag)
                try untouched()
                let count = writes
                XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0, tag)
                XCTAssertEqual(writes, count, "Without a change nothing is written, so the item does not call itself. " + tag)
                XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0, tag)
                XCTAssertEqual(try services(), before, tag)
                XCTAssertFalse(exists("tools"), tag)
            }
        }
    }

    /// Blocked at home for a time, and over at work, without a click.
    func testWhatIsOverInAnotherLocationGivesEverythingBack() throws {
        let plan = try mac(Self.places)
        let before = try services()
        try write("1800000000", "now")
        var list = BlockList()
        try list.add("example.com", until: Date(timeIntervalSince1970: 1_800_000_100))
        try list.add("youtube.com", until: Date(timeIntervalSince1970: 1_800_000_200))
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        try go(to: "WORK-0")
        for (now, left) in [("1800000101", ["youtube.com"]), ("1800000201", [])] {
            try write(now, "now")
            XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
            XCTAssertEqual(try proxies("AAAA-9")?["ProxyAutoConfigURLString"] as? String, "http://pac.corp.example/wpad.dat")
            for id in ["AAAA-1", "BBBB-2", "BBBB-9"] { XCTAssertEqual(try isOurs(id), !left.isEmpty, id) }
        }
        XCTAssertEqual(try services(), before)
        XCTAssertFalse(exists("tools"))
    }

    /// The Mac goes to another location in the very moment of writing by name.
    func testTheLocationChangesInTheMiddle() throws {
        let plan = try mac(Self.places)
        let before = try services()
        try write("/Sets/WORK-0", "jump")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: Self.long))]).status, 0)
        XCTAssertEqual(try json("prefs.json")["CurrentSet"] as? String, "/Sets/WORK-0")
        XCTAssertEqual(try proxies("AAAA-9") as NSDictionary?, (before["AAAA-9"] as? NSDictionary)?["Proxies"] as? NSDictionary)
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertTrue(try isOurs("BBBB-9"))
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertEqual(try services(), before)
    }

    // MARK: When macOS refuses, and what the person did meanwhile

    /// A refused change of the settings says nothing, so it is looked at again and never taken for done.
    func testARefusedChangeOfTheNetworksIsToldAndTriedAgain() throws {
        let plan = try mac()
        let before = try services()
        // Another program is writing: the first time does not work and the second does.
        try write("1", "refuse")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"]))]).status, 0)
        XCTAssertTrue(try isOurs("AAAA-1"))
        try write("2", "refuse")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertEqual(try services(), before)
        XCTAssertFalse(exists("tools"))

        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"]))]).status, 0)
        let during = try services()
        try write("1000", "refuse")
        let answer = try shell(["-c", plan.script(BlockList())])
        XCTAssertEqual(answer.status, 7)
        XCTAssertTrue(answer.error.contains("settings back"), answer.error)
        XCTAssertEqual(try services(), during)
        XCTAssertTrue(read("tools/brisa/networks").contains("BBBB-2 1 0 http://old.example/a.pac?x=*&y=1\n"), "What it had is not forgotten")
        XCTAssertTrue(plan.current().isEmpty)
        XCTAssertFalse(plan.isUnfinished(), "It has just been asked")
        XCTAssertTrue(plan.isUnfinished(at: Date().addingTimeInterval(60)))
        let item = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(read("item.plist").utf8), format: nil) as? [String: Any])
        XCTAssertEqual(item["StartInterval"] as? Int, 300)
        XCTAssertTrue(read("log").hasSuffix("launchctl bootstrap system " + home + "/item.plist\n"))
        // It does not open yet either, and then it does.
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 7)
        try f.fm.removeItem(atPath: home + "/refuse")
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertEqual(try services(), before)
        for name in ["tools", "item.plist"] { XCTAssertFalse(exists(name), name) }
        XCTAssertFalse(plan.isUnfinished(at: Date().addingTimeInterval(60)))
    }

    func testARefusedChangeWhileBlockingIsTold() throws {
        let plan = try mac()
        let before = try services()
        try write("1000", "refuse")
        for sites in [["example.com"], Self.long] {
            let answer = try shell(["-c", plan.script(BlockList(sites: sites))])
            XCTAssertEqual(answer.status, 7)
            XCTAssertTrue(answer.error.contains("refused a change"), answer.error)
            XCTAssertEqual(try services(), before)
            XCTAssertEqual(read("tools/brisa/networks"), "", "Nothing was written, so there is nothing to give back")
        }
        XCTAssertTrue(plan.named().contains(Self.long[0]), "The other layers are there")
        try f.fm.removeItem(atPath: home + "/refuse")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertEqual(try services(), before)
    }

    /// Only our two keys leave. What the person added in the meantime stays.
    func testAProxyAddedDuringTheBlockStays() throws {
        for sites in [["example.com"], Self.long] {
            for name in ["bin", "tools"] { try? f.fm.removeItem(atPath: home + "/" + name) }
            let plan = try mac()
            XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: sites))]).status, 0)
            for id in ["AAAA-1", "DDDD-4"] {
                XCTAssertTrue(try isOurs(id), id)
                try change { all in
                    var services = try XCTUnwrap(all["NetworkServices"] as? [String: [String: Any]])
                    var mine = try XCTUnwrap(services[id]?["Proxies"] as? [String: Any])
                    mine["HTTPSEnable"] = 1
                    mine["HTTPSProxy"] = "mine.example"
                    services[id]?["Proxies"] = mine
                    all["NetworkServices"] = services
                }
            }
            XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
            XCTAssertEqual(try proxies("DDDD-4") as NSDictionary?, ["HTTPSEnable": 1, "HTTPSProxy": "mine.example"])
            XCTAssertEqual(
                try proxies("AAAA-1") as NSDictionary?,
                ["ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1, "HTTPSEnable": 1, "HTTPSProxy": "mine.example"])
        }
    }

    func testWhatIsOverLeavesByItself() throws {
        let plan = try mac()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try write("1800000000", "now")
        var list = BlockList()
        try list.add("example.com", until: now.addingTimeInterval(3600))
        try list.add("youtube.com", until: now.addingTimeInterval(7200))
        try list.add("1.1.1.1", until: now.addingTimeInterval(3600))
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        XCTAssertEqual(plan.current(at: now), list)
        XCTAssertEqual(plan.current(at: now.addingTimeInterval(3601)).entries, ["youtube.com"], "Even before the item runs")
        let item = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(read("item.plist").utf8), format: nil) as? [String: Any])
        XCTAssertEqual((item["StartCalendarInterval"] as? [[String: Int]])?.count, 2)
        XCTAssertEqual(item["ProgramArguments"] as? [String], [home + "/tools/brisa/Brisa", "keep"])

        try write("1800003601", "now")
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertFalse(plan.named().contains("example.com"))
        XCTAssertTrue(plan.named().contains("www.youtube.com"))
        XCTAssertFalse(exists("rules"))
        let file = try XCTUnwrap(try proxies("AAAA-1")?["ProxyAutoConfigURLString"] as? String)
        XCTAssertEqual(BlockPlan.zones(ofAutomaticFile: file), Set(BlockList.zones("youtube.com")))

        try write("1800007300", "now")
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertFalse(exists("tools"))
        XCTAssertFalse(exists("item.plist"))
        XCTAssertEqual(read("hosts"), "##\n127.0.0.1\tlocalhost\n10.0.0.5 printer # mine")
        XCTAssertEqual(try json("store.json"), [:])
    }

    /// The line written in the list works for who threw Brisa away.
    func testEverythingComesOutWithoutBrisa() throws {
        let plan = try mac()
        let prefs = try json("prefs.json")
        let hosts = read("hosts")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"], addresses: ["1.1.1.1"]))]).status, 0)
        let line = try XCTUnwrap(read("tools/brisa/list").split(separator: "\n").first { $0.hasPrefix("# sudo ") })
        XCTAssertEqual(try shell(["-c", String(line.dropFirst("# sudo ".count))]).status, 0)
        XCTAssertEqual(read("hosts"), hosts)
        XCTAssertEqual(try json("prefs.json"), prefs)
        XCTAssertEqual(try json("store.json"), [:])
        for name in ["rules", "item.plist", "tools", "hosts.before-brisa"] { XCTAssertFalse(exists(name), name) }
    }

    /// The program of macOS that writes the domains cuts long lines.
    func testALongListGoesInParts() throws {
        let plan = try mac()
        let sites = (0..<400).map { "site-number-\($0).example.org" }.sorted()
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: sites))]).status, 0)
        let store = try json("store.json")
        XCTAssertGreaterThan(store.count, 3)
        let domains = store.allValues.compactMap { ($0 as? [String: Any])?["SupplementalMatchDomains"] as? [String] }.joined()
        XCTAssertEqual(domains.sorted(), sites)
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: Array(sites.prefix(3))))]).status, 0)
        XCTAssertEqual(try json("store.json").count, 1, "Parts that are not needed leave")
    }

    func testOnlyTheConnectionsOfSafariWithTheSiteEnd() throws {
        let plan = try mac()
        try write(
            """
            ,state,
            com.apple.WebKi.812,,
            tcp4 192.168.1.5:50001<->142.251.1.9:443,Established,
            tcp4 192.168.1.5:50002<->17.1.1.1:443,Established,
            quic6 2001:db8::5.50003<->2607:f8b0:4005:80b::200e.443,,
            tcp4 *:5000<->*:*,Listen,
            Google Chrome H.900,,
            tcp4 192.168.1.5:50004<->142.251.1.9:443,Established,
            """, "open")
        let near = ["142.251.", "2607:f8b0:", "bad'; id", ""]
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["youtube.com"]), near: near)]).status, 0)
        let cut = try XCTUnwrap((try json("pf.json")["anchors"] as? [String: String])?[BlockPlan.anchor + ".open"])
        XCTAssertEqual(
            cut,
            "block drop quick proto tcp from any port 50001 to 142.251.1.9 port 443\n"
                + "block drop quick proto tcp from 142.251.1.9 port 443 to any port 50001\n"
                + "block drop quick proto udp from any port 50003 to 2607:f8b0:4005:80b::200e port 443\n"
                + "block drop quick proto udp from 2607:f8b0:4005:80b::200e port 443 to any port 50003\n")
        XCTAssertTrue(read("log").contains("pfctl -q -k 0.0.0.0/0 -k 142.251.1.9\n"))
        XCTAssertFalse(read("tools/brisa/list").contains("near"), "They serve only once")
    }

    // MARK: What was there before

    func testListOfTheFirstVersionIsReadUpgradedAndRemoved() throws {
        let plan = try mac()
        let original = read("hosts")
        try write(original, "hosts.before-brisa")
        try write(
            original + "\n# Brisa blocked sites, begin\n# site youtube.com\n0.0.0.0 youtube.com\n:: youtube.com\n0.0.0.0 www.youtube.com\n:: www.youtube.com\n# Brisa blocked sites, end\n",
            "hosts")
        try write("block drop quick from any to 1.1.1.1\nblock drop quick from 1.1.1.1 to any\n", "rules")
        try write("<plist/>", "item.plist")
        XCTAssertTrue(plan.isOld)
        XCTAssertEqual(plan.current(), BlockList(sites: ["youtube.com"], addresses: ["1.1.1.1"]))
        XCTAssertEqual(try shell(["-c", plan.script(plan.current())]).status, 0)
        XCTAssertFalse(plan.isOld)
        XCTAssertEqual(plan.current(), BlockList(sites: ["youtube.com"], addresses: ["1.1.1.1"]))
        XCTAssertEqual(read("hosts").components(separatedBy: BlockPlan.begin).count, 2)
        XCTAssertTrue(plan.named().contains("studio.youtube.com"))
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertEqual(read("hosts"), original)
        for name in ["rules", "item.plist", "tools", "hosts.before-brisa"] { XCTAssertFalse(exists(name), name) }
    }

    /// One layer that cannot be put in place does not stop the others.
    func testAFileEditedByHandStopsOnlyItsLayer() throws {
        let plan = try mac()
        let broken = "127.0.0.1 localhost\n" + BlockPlan.begin + "\n0.0.0.0 a.com\n"
        try write(broken, "hosts")
        let answer = try shell(["-c", plan.script(BlockList(sites: ["example.com"]))])
        XCTAssertEqual(answer.status, 3)
        XCTAssertTrue(answer.error.contains("edited by hand"))
        XCTAssertEqual(read("hosts"), broken)
        XCTAssertEqual(try json("store.json").count, 1)
        XCTAssertEqual(try proxies("AAAA-1")?["ProxyAutoConfigEnable"] as? Int, 1)
        // Taking out works for the rest, and what is needed to try again stays.
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 3)
        XCTAssertEqual(try json("store.json"), [:])
        XCTAssertTrue(exists("tools/brisa/Brisa"))
        try write("127.0.0.1 localhost\n", "hosts")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertFalse(exists("tools"))
    }

    /// Writes the scripts for `Tools/check_block.py`, which runs them on a disposable machine.
    func testScriptsForTheSystem() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRISA_SCRIPTS"] else { throw XCTSkip("Only in the validation") }
        func save(_ text: String, _ name: String) throws {
            try text.write(toFile: folder + "/" + name + ".sh", atomically: true, encoding: .utf8)
        }
        let plan = BlockPlan.system
        try save(plan.script(BlockList(sites: ["youtube.com"], addresses: ["1.1.1.1", "2001:db8::/32"]), near: near("www.youtube.com")), "apply")
        try save(plan.script(BlockList()), "remove")
        // Too long for one line of the program that writes the settings.
        try save(plan.script(BlockList(sites: Self.long)), "long")
        var timed = BlockList()
        try timed.add("youtube.com", until: Date().addingTimeInterval(TimeInterval(ProcessInfo.processInfo.environment["BRISA_TIMED"] ?? "") ?? 900))
        try save(plan.script(timed), "timed")
        // What the first version of Brisa left on the Mac.
        let names = ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"].flatMap { ["0.0.0.0 " + $0, ":: " + $0] }
        try save(
            """
            set -e
            cp -p /etc/hosts /etc/hosts.before-brisa
            cat >> /etc/hosts <<'BRISA'
            # Brisa blocked sites, begin
            # site youtube.com
            \(names.joined(separator: "\n"))
            # Brisa blocked sites, end
            BRISA
            printf 'block drop quick from any to 1.1.1.1\nblock drop quick from 1.1.1.1 to any\n' > \(plan.rules)
            cat > \(plan.daemon) <<'BRISA'
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>Label</key><string>org.brisa.blocker</string>
            <key>ProgramArguments</key><array><string>/sbin/pfctl</string><string>-q</string><string>-E</string><string>-a</string><string>\(BlockPlan.anchor)</string><string>-f</string><string>\(plan.rules)</string></array>
            <key>RunAtLoad</key><true/></dict></plist>
            BRISA
            pfctl -q -E -a \(BlockPlan.anchor) -f \(plan.rules)
            dscacheutil -flushcache; killall -HUP mDNSResponder

            """, "first")
    }

    /// As the app does it: where the site lives now.
    private func near(_ name: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = 1
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var found = [String]()
        var next = list
        while let item = next {
            var text = [CChar](repeating: 0, count: 128)
            if getnameinfo(item.pointee.ai_addr, item.pointee.ai_addrlen, &text, 128, nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
            next = item.pointee.ai_next
        }
        return BlockPlan.near(found)
    }

    // MARK: The truth about it

    func testReportSaysWhatIsOpenAndWhatToDo() throws {
        let list = BlockList(sites: ["example.com", "youtube.com"], addresses: ["1.1.1.1"])
        var good = BlockFacts()
        good.named = Set(list.sites)
        good.routed = Set(list.sites)
        good.covered = Set(list.sites)
        XCTAssertTrue(BlockReport(list, good).holds)
        XCTAssertNil(BlockReport(list, good).advice)
        XCTAssertNil(BlockReport(BlockList(), BlockFacts()).advice)

        var facts = good
        facts.routed = ["example.com"]
        var report = BlockReport(list, facts)
        XCTAssertEqual(report.states, ["example.com": .blocked, "youtube.com": .open, "1.1.1.1": .blocked])
        XCTAssertEqual(report.advice?.title, "youtube.com is still open")
        XCTAssertEqual(report.advice?.action, .apply)
        XCTAssertTrue(report.advice?.text.contains("missing") == true)

        facts = good
        facts.reached = ["youtube.com", "1.1.1.1"]
        report = BlockReport(list, facts)
        XCTAssertFalse(report.holds)
        XCTAssertEqual(report.advice?.title, "2 entries are still open")
        XCTAssertTrue(report.advice?.text.contains("VPN") == true, "Nothing is missing, so something goes around it")

        facts = good
        facts.automatic = .other
        report = BlockReport(list, facts)
        XCTAssertEqual(report.states["youtube.com"], .partly)
        XCTAssertEqual(report.states["1.1.1.1"], .blocked)
        XCTAssertEqual(report.advice?.action, .network)

        let safari = Browser(id: "com.apple.Safari", name: "Safari")
        let chrome = Browser(id: "com.google.Chrome", name: "Google Chrome")
        facts = good
        facts.open = [safari]
        report = BlockReport(list, facts)
        XCTAssertTrue(report.holds, "Nobody can open it again, but what was open is told")
        XCTAssertEqual(report.advice?.button, "Reopen Safari")
        facts.open = [safari, chrome]
        XCTAssertTrue(BlockReport(list, facts).advice?.text.hasPrefix("Safari and Google Chrome were open") == true)
        XCTAssertTrue(safari.isApple && !chrome.isApple)

        facts = good
        facts.kept = false
        XCTAssertEqual(BlockReport(list, facts).advice?.action, .items)
        facts = good
        facts.automatic = .missing
        XCTAssertTrue(BlockReport(list, facts).holds)
        XCTAssertEqual(BlockReport(list, facts).advice?.action, .network)
        XCTAssertNil(BlockReport(BlockList(addresses: ["1.1.1.1"]), facts).advice)
        facts = good
        facts.old = true
        XCTAssertEqual(BlockReport(list, facts).advice?.button, "Strengthen")
        facts = good
        facts.loaded = false
        XCTAssertEqual(BlockReport(list, facts).states["1.1.1.1"], .open)
    }

    func testConnectionsThatTheFirewallDoesNotSee() {
        let flows = Flow.read(
            """
            ,state,
            com.apple.WebKi.812,,
            tcp4 192.168.1.5:50001<->142.251.1.9:443,Established,
            quic4 192.168.1.5:50002<->142.251.1.9:443,,
            quic6 2001:db8::5%en0.50003<->2607:f8b0:4005:80b::200e.443,,
            quic4 192.168.1.5:50004<->17.1.1.1:443,,
            tcp4 *:22<->*:*,Listen,
            Google Chrome H.900,,
            quic4 192.168.1.5:50005<->142.251.1.9:443,,
            """)
        XCTAssertEqual(flows.count, 6)
        XCTAssertEqual(flows.filter { $0.isHidden(near: ["142.251.", "2607:f8b0:"]) }.map(\.port), ["50002", "50003"])
        XCTAssertEqual(flows.last?.program, "Google Chrome H.900")
        XCTAssertEqual(flows[2].address, "2607:f8b0:4005:80b::200e")
    }

    func testSpansOfTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(BlockSpan.always.end(from: now))
        XCTAssertEqual(BlockSpan.hour.end(from: now), now.addingTimeInterval(3600))
        let tomorrow = try XCTUnwrap(BlockSpan.tomorrow.end(from: now, calendar: calendar))
        XCTAssertGreaterThan(tomorrow, now)
        XCTAssertLessThanOrEqual(tomorrow.timeIntervalSince(now), 86400)
        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: tomorrow), DateComponents(hour: 0, minute: 0))
    }

    func testAnAddressInsideARangeIsClosed() {
        let list = BlockList(addresses: ["198.51.100.0/24", "2001:db8::/32", "203.0.113.7"])
        for address in ["198.51.100.9", "2001:db8::5", "203.0.113.7"] { XCTAssertTrue(list.closes(address), address) }
        for address in ["198.51.101.9", "2001:db9::5", "203.0.113.8", "", "x"] { XCTAssertFalse(list.closes(address), address) }
    }

    func testOneAddressOfEachEntryIsTried() {
        XCTAssertEqual(BlockList.sample("1.1.1.1"), "1.1.1.1")
        XCTAssertEqual(BlockList.sample("203.0.113.0/24"), "203.0.113.1")
        XCTAssertEqual(BlockList.sample("2001:db8:1::/48"), "2001:db8:1::1")
        XCTAssertNil(BlockList.sample("example.com"))
    }

    func testSeveralEntriesAtOnce() {
        XCTAssertEqual(BlockList.parts("youtube.com, x.com;\n 1.1.1.1  "), ["youtube.com", "x.com", "1.1.1.1"])
        XCTAssertEqual(BlockList.parts(" ,; "), [])
    }

    // MARK: Safety

    /// The script runs as the administrator. Only letters, digits and a few signs reach it, whatever is asked for.
    func testNothingBecomesACommand() throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-.:/ ")
        var list = BlockList()
        for text in ["youtube.com", "xn--80ak6aa92e.com", "1.2.3.0/24", "2001:DB8::/33"] { try list.add(text, until: Date(timeIntervalSince1970: 2e9)) }
        for text in ["a.com\nroot", "a.com;id", "a.com`id`", "$HOME.com", "a'b.com", "a\"b.com", "a.com BRISA", "ａ.com", "a.com\0", "é.com", "a_b.com", "*.com"] {
            XCTAssertThrowsError(try list.add(text), text)
        }
        XCTAssertEqual(list.entries, ["xn--80ak6aa92e.com", "youtube.com", "1.2.3.0/24", "2001:db8::/33"])
        let near = ["1.2.3.", "$(id)", "1.2.3.\nsite evil.com 0", "'", "2607:"]
        for line in BlockPlan.system.lines(list, near: near) {
            XCTAssertTrue(line.allSatisfy(allowed.contains), line)
            XCTAssertTrue(["site", "address", "name", "zone", "near"].contains(line.prefix { $0 != " " }), line)
        }
        XCTAssertEqual(
            BlockPlan.near(["142.251.1.9", "142.251.1.10", "2607:f8b0:4005:80b::200e", "0.0.0.0", "::", "x"]), ["142.251.", "2607:f8b0:"])
        // The program that stays is the same for every list.
        XCTAssertFalse(BlockPlan.system.program.contains("youtube"))
        XCTAssertFalse(BlockPlan.system.program.contains("\nBRISA\n"))
        // Everything known by Brisa passes the same check as what the person writes.
        for site in ["youtube.com", "facebook.com", "instagram.com", "tiktok.com", "x.com", "twitter.com", "reddit.com", "netflix.com", "whatsapp.com", "discord.com", "twitch.tv", "linkedin.com", "pinterest.com", "telegram.org"] {
            for name in BlockList.names(site) + BlockList.zones(site) {
                var one = BlockList()
                XCTAssertNoThrow(try one.add(name), name)
            }
        }
    }

    /// The item of the system may run at the same time as a change. It works on the list of before and leaves the new one.
    func testANewListIsNeverLostToTheOneBeforeIt() throws {
        let plan = try mac()
        try write("1800000000", "now")
        var list = BlockList()
        try list.add("example.com", until: Date(timeIntervalSince1970: 1_800_000_100))
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        XCTAssertFalse(exists("tools/brisa/wanted"))
        try write("site other.org 0\nname other.org\nzone other.org\n", "tools/brisa/wanted")
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertEqual(plan.current(at: Date(timeIntervalSince1970: 1_800_000_000)), list)
        // Even when everything of before is over.
        try write("1800000101", "now")
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "keep"]).status, 0)
        XCTAssertTrue(exists("tools/brisa/wanted"))
        XCTAssertEqual(try shell([home + "/tools/brisa/Brisa", "apply"]).status, 0)
        XCTAssertEqual(plan.current().entries, ["other.org"])
        XCTAssertTrue(plan.named().contains("other.org"))
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertFalse(exists("tools"))
    }

    func testAFolderPreparedBySomebodyElseIsNotTrusted() throws {
        let plan = try mac()
        try f.fm.createDirectory(atPath: home + "/tools", withIntermediateDirectories: true)
        try f.fm.createDirectory(atPath: home + "/trap", withIntermediateDirectories: true)
        try write("mine", "trap/list")
        try f.fm.createSymbolicLink(atPath: home + "/tools/brisa", withDestinationPath: home + "/trap")
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"]))]).status, 0)
        XCTAssertEqual(read("trap/list"), "mine")
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: home + "/trap"), ["list"])
        XCTAssertEqual(try f.fm.attributesOfItem(atPath: home + "/tools/brisa")[.type] as? FileAttributeType, .typeDirectory)
        XCTAssertEqual(try shell(["-c", plan.script(BlockList())]).status, 0)
        XCTAssertTrue(exists("tools"), "It was there before")
    }

    func testAutomaticFileKnowsWhereANameEnds() throws {
        let plan = try mac()
        XCTAssertEqual(try shell(["-c", plan.script(BlockList(sites: ["example.com"]))]).status, 0)
        let address = try XCTUnwrap(try proxies("AAAA-1")?["ProxyAutoConfigURLString"] as? String)
        XCTAssertTrue(address.hasPrefix(BlockPlan.signature))
        let text = String(decoding: try XCTUnwrap(Data(base64Encoded: String(address.split(separator: ",")[1]))), as: UTF8.self)
        try write(
            text + "\nvar out=[];[\"example.com\",\"WWW.Example.com.\",\"a.b.example.com\",\"notexample.com\",\"example.com.evil.org\",\"com\",\"\"].forEach(function(h){out.push(FindProxyForURL(\"https://\"+h,h)==\"DIRECT\"?0:1)});console.log(out.join(\"\"))",
            "file.js")
        guard let node = ["/usr/bin/node", "/usr/local/bin/node", "/opt/homebrew/bin/node", "/opt/node22/bin/node"].first(where: f.fm.isExecutableFile)
        else { throw XCTSkip("Needs node to run the file") }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: node)
        task.arguments = [home + "/file.js"]
        task.standardOutput = pipe
        try task.run()
        XCTAssertEqual(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), "1110000\n")
        XCTAssertNil(BlockPlan.zones(ofAutomaticFile: "http://example.com/proxy.pac"))
    }

    /// What Brisa writes to block is not a finding of what Brisa checks, and nobody hides behind its name.
    func testTheProtectionKnowsWhatTheBlockWrites() throws {
        let plan = try mac()
        var list = BlockList(addresses: ["198.51.100.7"])
        try list.add("youtube.com", until: Date(timeIntervalSinceNow: 3600))
        XCTAssertEqual(try shell(["-c", plan.script(list)]).status, 0)
        let address = try XCTUnwrap(try proxies("AAAA-1")?["ProxyAutoConfigURLString"] as? String)
        func proxy(_ address: String) -> Finding? { Detours.proxy(["ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": address]) }
        XCTAssertNil(proxy(address))
        XCTAssertEqual(address, BlockPlan.automaticFile(BlockList.zones("youtube.com")))
        let file = String(decoding: try XCTUnwrap(Data(base64Encoded: String(address.split(separator: ",")[1]))), as: UTF8.self)
        for other in [
            file.replacingOccurrences(of: "\"DIRECT\"", with: "\"PROXY 203.0.113.9:80\""),
            file.replacingOccurrences(of: "|.youtu.be|", with: "|\";return\"PROXY 203.0.113.9:80\";var c=\"|"), file + "\nh=1", "// Brisa\n",
        ] {
            XCTAssertNotEqual(other, file)
            let address = "data:application/x-ns-proxy-autoconfig;base64," + Data(other.utf8).base64EncodedString()
            XCTAssertTrue(address.hasPrefix(BlockPlan.signature))
            XCTAssertNotNil(proxy(address), other)
        }
        XCTAssertTrue(Detours.hosts(read("hosts"), place: "/etc/hosts").allSatisfy { $0.level == .notice })

        // The program and the item of the system, as the live protection sees them when they arrive.
        let program = home + "/tools/brisa/Brisa"
        let rules = MalwareRules(OwnRules.source)
        var count = ScanCount()
        for path in [program, home + "/item.plist", home + "/tools/brisa/list", home + "/rules"] {
            XCTAssertEqual(MalwareScan.check(file: path, rules: rules, hasher: { _, _ in "" }, everything: true, count: &count), [], path)
        }
        XCTAssertEqual(count.read, 4)
        // In its real place, because here everything is in a folder of temporary files.
        let place = BlockPlan.system.folder + "/Brisa"
        let text = read("item.plist").replacingOccurrences(of: program, with: place)
        let item = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [String: Any])
        let behavior = Habits.judge(read("tools/brisa/Brisa"), alone: true)
        let resident = Residents.launch("/Library/LaunchDaemons/org.brisa.blocker.plist", item) {
            Tenant(exists: $0 == place, maker: .nobody, script: true, behavior: behavior)
        }
        XCTAssertEqual(resident.program, place)
        XCTAssertNil(resident.finding)
    }

    private static let tools = #"""
        #!/usr/bin/python3
        # False programs of macOS. Each keeps its state in a file beside the test.
        import json, os, re, shlex, sys, time
        home = "HOME"; me = os.path.basename(sys.argv[0]); args = sys.argv[1:]
        def load(n, d):
            p = home + "/" + n
            return json.load(open(p)) if os.path.exists(p) else d
        def save(n, v): json.dump(v, open(home + "/" + n, "w"))
        def log(text):
            with open(home + "/log", "a") as f: f.write(text[:200] + "\n")
        def refused():
            p = home + "/refuse"
            n = int(open(p).read()) if os.path.exists(p) else 0
            if n: open(p, "w").write(str(n - 1))
            return n > 0
        log(" ".join([me] + args))
        if me == "install":
            keep = []; i = 0
            while i < len(args):
                if args[i] in ("-o", "-g"): i += 2; continue
                keep.append(args[i]); i += 1
            os.execv("/usr/bin/install", ["install"] + keep)
        elif me == "date":
            print(open(home + "/now").read().strip() if os.path.exists(home + "/now") else int(time.time()))
        elif me == "sysctl": print("SESSION")
        elif me == "sleep": time.sleep(0.01 if args[0] == "1" else float(args[0]))
        elif me == "nettop":
            if os.path.exists(home + "/open"): print(open(home + "/open").read())
        elif me == "networksetup":
            # By name, and only in the location of now, as the real one.
            prefs = load("prefs.json", {})
            if os.path.exists(home + "/jump"): prefs["CurrentSet"] = open(home + "/jump").read(); os.remove(home + "/jump")
            for id in prefs["Sets"][prefs["CurrentSet"].split("/")[2]]["Network"]["Service"]:
                s = prefs["NetworkServices"].get(id, {})
                if s.get("UserDefinedName") == args[1]:
                    if refused(): sys.stdout.write("** Error: Unable to commit changes to network database.\n"); sys.exit(7)
                    s.setdefault("Proxies", {"ExceptionsList": ["*.local", "169.254/16"], "FTPPassive": 1}).update(ProxyAutoConfigEnable=1, ProxyAutoConfigURLString=args[2])
                    save("prefs.json", prefs); sys.exit(0)
            sys.exit(4)
        elif me == "pfctl":
            pf = load("pf.json", {"tokens": [], "anchors": {}})
            a = args[args.index("-a") + 1] if "-a" in args else ""
            if "-E" in args:
                t = str(1001 + len(pf["tokens"])); pf["tokens"].append(t); sys.stderr.write("pf enabled\nToken : %s\n" % t)
            elif "-X" in args: pf["tokens"].remove(args[args.index("-X") + 1])
            elif "-f" in args: pf["anchors"][a] = open(args[args.index("-f") + 1]).read()
            elif "-F" in args: pf["anchors"].pop(a, None)
            elif args[-1] == "References": print("\n".join("1 pfctl %s 0 days" % t for t in pf["tokens"]))
            elif args[-1] == "info": print("Status: " + ("Enabled" if pf["tokens"] else "Disabled"))
            save("pf.json", pf)
        elif me == "scutil":
            prefs = load("prefs.json", {}); store = load("store.json", {}); d = {}; real = "--prefs" in args
            def find(path, make=False):
                at = prefs; keys = path.strip("/").split("/")
                for k in keys[:-1]: at = at[k]
                return at, keys[-1]
            for line in sys.stdin:
                line = line.rstrip("\n")
                if len(line) > 2000: line = line[:2000]
                w = shlex.split(line)
                if not w: continue
                if w[0] == "list" and real:
                    at, k = find(w[1])
                    for i, k in enumerate(at.get(k, {})): print("  path [%d] = %s/%s" % (i, w[1], k))
                elif w[0] == "list":
                    for i, k in enumerate(k for k in store if re.fullmatch(line.split(" ", 1)[1], k)): print("  subKey [%d] = %s" % (i, k))
                elif w[0] == "get" and w[1] == "/": d = {k: v for k, v in prefs.items() if not isinstance(v, dict)}
                elif w[0] == "get":
                    at, k = find(w[1])
                    if k in at: d = dict(at[k])
                    else: print("  No such key")
                elif w[0] == "d.init": d = {}
                elif w[0] == "d.show":
                    print("<dictionary> {")
                    for k, v in d.items():
                        if isinstance(v, list): print("  %s : <array> {" % k); [print("    %d : %s" % (i, x)) for i, x in enumerate(v)]; print("  }")
                        elif isinstance(v, dict): print("  %s : <dictionary> {\n  }" % k)
                        else: print("  %s : %s" % (k, v))
                    print("}")
                elif w[0] == "d.remove": d.pop(w[1], None)
                elif w[0] == "d.add": d[w[1]] = int(w[3]) if w[2] == "#" else w[3:] if w[2] == "*" else w[2]
                elif w[0] == "set" and real: at, k = find(w[1]); at[k] = dict(d)
                elif w[0] == "set": store[w[1]] = dict(d)
                elif w[0] == "remove" and real: at, k = find(w[1]); at.pop(k)
                elif w[0] == "remove": store.pop(w[1])
                elif w[0] == "commit":
                    # The real one also says yes when macOS refuses.
                    log("commit")
                    if refused(): print("Operation not permitted\npreference changes abandoned"); prefs = load("prefs.json", {})
                    else: save("prefs.json", prefs)
            save("store.json", store)
        """#
}
