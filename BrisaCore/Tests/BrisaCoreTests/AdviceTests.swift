import XCTest

@testable import BrisaCore

final class AdviceTests: XCTestCase {
    // MARK: Processes

    func testOnlyOwnProgramsOutsideTheSystemCanStop() {
        func decide(_ name: String, _ path: String, uid: UInt32 = 501, app: Bool = false, mine: Bool = false) -> StopKind {
            ProcessPolicy.decide(name: name, path: path, uid: uid, me: 501, app: app, mine: mine)
        }
        XCTAssertEqual(decide("Editor", "/Applications/Editor.app/Contents/MacOS/Editor", app: true), .quit)
        XCTAssertEqual(decide("Music", "/System/Applications/Music.app/Contents/MacOS/Music", app: true), .quit)
        XCTAssertEqual(decide("node", "/opt/homebrew/bin/node"), .stop)
        XCTAssertEqual(decide("yes", "/usr/bin/yes"), .stop)
        for (name, path) in [
            ("Finder", "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"),
            ("Dock", "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock"),
            ("Fake", "/Users/a/loginwindow"), ("cfprefsd", "/usr/sbin/cfprefsd"),
            ("com.apple.WebKit.WebContent", "/System/Library/Frameworks/WebKit.framework/WebContent"),
            ("rapportd", "/usr/libexec/rapportd"), ("lost", ""), ("relative", "bin/tool"),
        ] {
            XCTAssertFalse(decide(name, path, app: name == "Finder" || name == "Dock").allowed, name)
        }
        XCTAssertFalse(decide("httpd", "/opt/homebrew/bin/httpd", uid: 0).allowed)
        XCTAssertFalse(decide("Brisa", "/Applications/Brisa.app/Contents/MacOS/Brisa", app: true, mine: true).allowed)
    }

    func testHelpersBelongToTheOutermostApp() {
        XCTAssertEqual(
            ProcessPolicy.owner("/Applications/Web.app/Contents/Frameworks/Web Helper.app/Contents/MacOS/Web Helper"),
            "/Applications/Web.app")
        XCTAssertNil(ProcessPolicy.owner("/opt/homebrew/bin/node"))
        XCTAssertNil(ProcessPolicy.owner(""))
    }

    // MARK: Network

    func testAddressScopes() {
        let expected: [(String, AddressScope)] = [
            ("127.0.0.1", .loopback), ("169.254.10.1", .link), ("10.1.2.3", .local), ("172.16.0.1", .local),
            ("172.32.0.1", .open), ("192.168.0.9", .local), ("100.64.1.1", .shared), ("100.128.0.1", .open),
            ("8.8.4.4", .open), ("::1", .loopback), ("fe80::1", .link), ("febf::1", .link), ("fd00::1", .local),
            ("2001:db8::1", .open),
        ]
        for (address, scope) in expected { XCTAssertEqual(AddressScope(address), scope, address) }
    }

    /// macOS always keeps tunnels of its own. Only one with a real address counts, and only the way out makes it whole.
    func testVPNIsATunnelWithAnAddress() {
        XCTAssertTrue(Connection.isTunnel("utun4"))
        XCTAssertTrue(Connection.isTunnel("ppp0"))
        XCTAssertFalse(Connection.isTunnel("en0"))
        XCTAssertFalse(Connection.isTunnel("tunnelbear"))
        func tunnel(_ id: String, _ ipv4: [String], _ ipv6: [String], active: Bool = true) -> Connection {
            Connection(id: id, title: "", kind: .tunnel, ipv4: ipv4, ipv6: ipv6, active: active)
        }
        let wifi = Connection(id: "en0", title: "Wi-Fi", kind: .wifi, ipv4: ["192.168.0.9"], ipv6: [], active: true)
        let own = tunnel("utun0", [], ["fe80::aa"])
        XCTAssertTrue(Tunnel.find([wifi, own], outgoing: ["192.168.0.9"]).isEmpty)
        XCTAssertTrue(Tunnel.find([tunnel("utun3", ["10.8.0.2"], [], active: false)], outgoing: []).isEmpty)
        let office = tunnel("utun4", ["10.8.0.2"], [])
        let mesh = tunnel("utun5", ["100.90.1.2"], ["fd7a:115c:a1e0::1"])
        let found = Tunnel.find([wifi, own, mesh, office], outgoing: ["10.8.0.2"], names: ["utun4": "Office"])
        XCTAssertEqual(found.map(\.name), ["Office", "Tailscale"])
        XCTAssertEqual(found.map(\.whole), [true, false])
    }

    func testTrafficNeedsTwoReadingsOfTheSameInterface() throws {
        func link(_ id: String, _ received: UInt64, _ sent: UInt64) -> Connection {
            Connection(id: id, title: "", kind: .wifi, ipv4: [], ipv6: [], active: true, received: received, sent: sent)
        }
        let start = Date(timeIntervalSince1970: 1000)
        let old = (link("en0", 1000, 500), start)
        let value = try XCTUnwrap(Traffic(from: old, to: (link("en0", 5000, 700), start + 2)))
        XCTAssertEqual(value.down, 2000)
        XCTAssertEqual(value.up, 100)
        XCTAssertNil(Traffic(from: old, to: (link("en0", 10, 700), start + 2)), "The counter started again")
        XCTAssertNil(Traffic(from: old, to: (link("en1", 5000, 700), start + 2)))
        XCTAssertNil(Traffic(from: old, to: (link("en0", 5000, 700), start)))
    }

    func testPublicAddressAcceptsOnlyAnAddress() {
        let value = PublicAddress("fl=1\nip=203.0.113.7\nts=1\nloc=BR\nwarp=off\n")
        XCTAssertEqual(value?.address, "203.0.113.7")
        XCTAssertEqual(value?.country, "BR")
        XCTAssertEqual(PublicAddress("ip=2001:db8::1")?.address, "2001:db8::1")
        XCTAssertNil(PublicAddress("<html>ip=<b>1</b></html>"))
        XCTAssertNil(PublicAddress("ip=not an address"))
        XCTAssertNil(PublicAddress(""))
    }

    // MARK: Assistants

    func testBriefingLeavesOutWhoThePersonIs() {
        let text = Briefing.compose(
            question: " Why is it slow? ",
            facts: [
                (.processes, ["ana's Tool at /Users/ana/bin/tool · 90%", "Banana · 2%"]), (.network, []),
            ], home: "/Users/ana", user: "ana")
        XCTAssertTrue(text.hasPrefix("Why is it slow?\n"))
        XCTAssertTrue(text.contains("- me's Tool at ~/bin/tool · 90%"))
        XCTAssertTrue(text.contains("- Banana · 2%"))
        XCTAssertFalse(text.contains("## Network"))
        XCTAssertFalse(text.contains("/Users/"))
    }

    func testCommandsKeepOddPathsTogether() {
        let path = "/Applications/It's mine/Brisa.app/Contents/MacOS/Brisa"
        for assistant in Assistant.allCases {
            XCTAssertTrue(assistant.command(path).contains("'/Applications/It'\\''s mine/Brisa.app/Contents/MacOS/Brisa' mcp"))
        }
        XCTAssertTrue(Assistant.settings(path).contains("\"command\" : \"" + path + "\""))
    }

    private var bridge: Bridge {
        Bridge(
            version: "1",
            tools: [
                .init("overview", title: "Overview", about: "All") { _ in "fine\nsecond line" },
                .init("processes", title: "Processes", about: "List", choice: ("sort", ["cpu", "memory"])) {
                    "by " + ($0 ?? "cpu")
                },
            ])
    }
    private func ask(_ line: String) async throws -> [String: Any] {
        let answer = await bridge.answer(line)
        let text = try XCTUnwrap(answer)
        XCTAssertFalse(text.contains("\n"), "One message per line")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testBridgeSpeaksTheProtocol() async throws {
        let hello = try await ask(
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        XCTAssertEqual(hello["id"] as? Int, 1)
        XCTAssertEqual((hello["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        let newer = try await ask(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        XCTAssertEqual(newer["id"] as? String, "a")
        XCTAssertEqual((newer["result"] as? [String: Any])?["protocolVersion"] as? String, Bridge.versions[0])
        let silent = await bridge.answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        XCTAssertNil(silent)
        let blank = await bridge.answer("  \n")
        XCTAssertNil(blank)

        let list = try await ask(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = try XCTUnwrap((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["overview", "processes"])
        for tool in tools {
            XCTAssertEqual((tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, true)
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object")
        }
    }

    func testBridgeRunsToolsAndRefusesTheRest() async throws {
        func text(_ answer: [String: Any]) -> String? {
            (((answer["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String
        }
        let plain = try await ask(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"overview"}}"#)
        XCTAssertEqual(text(plain), "fine\nsecond line")
        let sorted = try await ask(
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"processes","arguments":{"sort":"memory"}}}"#)
        XCTAssertEqual(text(sorted), "by memory")
        let wrong = try await ask(
            #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"processes","arguments":{"sort":"x"}}}"#)
        XCTAssertEqual((wrong["result"] as? [String: Any])?["isError"] as? Bool, true)
        for line in [
            #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"delete"}}"#,
            #"{"jsonrpc":"2.0","id":7,"method":"resources/list"}"#, "not json",
        ] {
            let answer = try await ask(line)
            XCTAssertNotNil(answer["error"], line)
        }
    }
}
