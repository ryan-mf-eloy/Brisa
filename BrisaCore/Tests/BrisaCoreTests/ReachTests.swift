import XCTest

@testable import BrisaCore

/// Blocking, connection of assistants, chat and speed: the parts that decide what is written and what is read.
final class ReachTests: XCTestCase {
    // MARK: Blocking

    func testSitesAndAddressesAreCleanedAndChecked() throws {
        var list = BlockList()
        for text in ["https://www.Example.com/path?x=1", "example.com", "sub.example.co.uk:8080", " news.site.org. "] { try list.add(text) }
        XCTAssertEqual(list.sites, ["example.com", "news.site.org", "sub.example.co.uk"])
        for text in ["203.0.113.7", "198.51.100.99/24", "2001:DB8::1", "2001:db8:1::ff/48"] { try list.add(text) }
        XCTAssertEqual(list.addresses, ["198.51.100.0/24", "2001:db8:1::/48", "2001:db8::1", "203.0.113.7"])
        list.remove("example.com")
        list.remove("203.0.113.7")
        XCTAssertEqual(list.sites.count + list.addresses.count, 5)
    }

    func testWhatWouldBreakTheConnectionIsRefused() {
        var list = BlockList()
        func problem(_ text: String, _ needed: [String] = []) -> BlockList.Problem? {
            do { try list.add(text, needed: needed) } catch { return error as? BlockList.Problem }
            return nil
        }
        for text in ["", "example", "exa mple.com", "a'; rm -rf /; '.com", "$(id).com", "-a.com", "1.2.3", "1.2.3.999", "1.2.3.4/33", "example.123", "a\nb.com", "a..b.com"] {
            XCTAssertEqual(problem(text), .unreadable, text)
        }
        for text in ["127.0.0.1", "::1", "0.0.0.0", "255.255.255.255", "224.0.0.1", "fe80::1", "mac.local", "169.254.1.1"] {
            XCTAssertEqual(problem(text), .local, text)
        }
        XCTAssertEqual(problem("0.0.0.0/0"), .tooWide)
        XCTAssertEqual(problem("::/0"), .tooWide)
        XCTAssertEqual(problem("192.168.1.1", ["192.168.1.1"]), .needed)
        XCTAssertEqual(problem("192.168.0.0/16", ["10.0.0.1", "192.168.1.1"]), .needed)
        XCTAssertNil(problem("192.168.2.0/24", ["192.168.1.1"]))
        XCTAssertEqual(list, BlockList(addresses: ["192.168.2.0/24"]))
    }

    /// Runs the real script on copies of the files. The firewall is not touched.
    func testScriptWritesOnlyItsPartAndTakesItOut() throws {
        let f = try Fixture()
        defer { f.clean() }
        let hosts = f.home + "/hosts"
        let original = "##\n127.0.0.1\tlocalhost\n10.0.0.5 printer # mine"
        try original.write(toFile: hosts, atomically: true, encoding: .utf8)
        let plan = BlockPlan(hosts: hosts, rules: f.home + "/rules", daemon: f.home + "/daemon.plist", live: false)
        func run(_ list: BlockList) throws -> Int32 {
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", plan.script(list)]
            shell.standardError = FileHandle.nullDevice
            try shell.run()
            shell.waitUntilExit()
            return shell.terminationStatus
        }
        let list = BlockList(sites: ["example.com", "news.site.org"], addresses: ["198.51.100.0/24", "2001:db8::1"])
        XCTAssertEqual(try run(list), 0)
        XCTAssertEqual(plan.current(), list)
        XCTAssertEqual(try run(list), 0, "Twice is the same as once")
        let text = try String(contentsOfFile: hosts, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(original + "\n"))
        XCTAssertTrue(text.contains("\n0.0.0.0 www.example.com\n:: www.example.com\n"))
        XCTAssertTrue(text.contains("\n0.0.0.0 m.example.com\n"))
        XCTAssertTrue(text.contains("\n# site example.com\n"))
        XCTAssertEqual(text.components(separatedBy: BlockPlan.begin).count, 2)
        let daemon = try XCTUnwrap(f.fm.contents(atPath: f.home + "/daemon.plist"))
        let property = try PropertyListSerialization.propertyList(from: daemon, format: nil) as? [String: Any]
        XCTAssertEqual(property?["ProgramArguments"] as? [String], [f.home + "/org.brisa.blocker/Brisa", "keep"])
        XCTAssertEqual(try String(contentsOfFile: hosts + ".before-brisa", encoding: .utf8), original)
        XCTAssertEqual(try run(BlockList(sites: ["other.org"])), 0)
        XCTAssertEqual(plan.current(), BlockList(sites: ["other.org"]))
        XCTAssertFalse(f.fm.fileExists(atPath: f.home + "/rules"))
        XCTAssertEqual(try run(BlockList()), 0)
        XCTAssertEqual(try String(contentsOfFile: hosts, encoding: .utf8), original, "Letter by letter")
        for left in ["hosts.before-brisa", "daemon.plist", "org.brisa.blocker"] {
            XCTAssertFalse(f.fm.fileExists(atPath: f.home + "/" + left), left)
        }
        // Windows line endings and a byte that is not text, as other tools leave them.
        var odd = Data("127.0.0.1 localhost\r\n# caf".utf8)
        odd.append(contentsOf: [0xE9, 13, 10])
        try odd.write(to: URL(fileURLWithPath: hosts))
        XCTAssertEqual(try run(BlockList(sites: ["example.com"])), 0)
        XCTAssertEqual(plan.current().sites, ["example.com"], "What was blocked can always be seen and undone")
        XCTAssertEqual(try run(BlockList()), 0)
        XCTAssertEqual(FileManager.default.contents(atPath: hosts), odd)
        // A file edited by hand in the middle of the part of Brisa is left alone.
        let broken = original + "\n" + BlockPlan.begin + "\n0.0.0.0 a.com\n"
        try broken.write(toFile: hosts, atomically: true, encoding: .utf8)
        XCTAssertEqual(try run(BlockList()), 3)
        XCTAssertEqual(try String(contentsOfFile: hosts, encoding: .utf8), broken)
    }

    // MARK: Assistants

    func testConnectorKeepsTheRestOfTheFile() throws {
        let program = "/Applications/Brisa.app/Contents/MacOS/Brisa"
        for connector in Connector.allCases where connector != .codex {
            XCTAssertEqual(connector.state("", program: program), .off)
            let old = #"{"theme":"dark","mcpServers":{"other":{"command":"/bin/x","args":[]}}}"#
            let new = try connector.adding(old, program: program)
            XCTAssertEqual(connector.state(new, program: program), .on)
            XCTAssertEqual(connector.state(new, program: "/other/Brisa"), .moved)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(new.utf8)) as? [String: Any])
            XCTAssertEqual(object["theme"] as? String, "dark")
            XCTAssertEqual((object["mcpServers"] as? [String: Any])?.count, 2)
            let removed = try connector.removing(new)
            XCTAssertEqual(connector.state(removed, program: program), .off)
            XCTAssertTrue(removed.contains("/bin/x"))
            XCTAssertEqual(connector.state(try connector.adding("", program: program), program: program), .on)
            XCTAssertThrowsError(try connector.adding("{ // a comment\n}", program: program), "Never rewrite what was not understood")
            XCTAssertThrowsError(try connector.adding(#"{"mcpServers":[]}"#, program: program))
        }
    }

    func testConnectorForCodexKeepsTheRestOfTheFile() throws {
        let program = "/Applications/My \"Apps\"/Brisa"
        let old = "model = \"x\"\n\n[mcp_servers.other]\ncommand = \"y\"\n"
        let new = try Connector.codex.adding(old, program: program)
        XCTAssertTrue(new.hasPrefix(old))
        XCTAssertTrue(new.hasSuffix("[mcp_servers.brisa]\ncommand = \"/Applications/My \\\"Apps\\\"/Brisa\"\nargs = [\"mcp\"]\n"))
        XCTAssertEqual(Connector.codex.state(new, program: program), .on)
        XCTAssertEqual(Connector.codex.state(old, program: program), .off)
        XCTAssertEqual(try Connector.codex.adding(new, program: program), new)
        let middle = "[mcp_servers.brisa]\ncommand = \"/old\"\n[mcp_servers.brisa.env]\nA = \"1\"\n[tools]\nz = 1\n"
        XCTAssertEqual(Connector.codex.state(middle, program: program), .moved)
        XCTAssertEqual(try Connector.codex.removing(middle), "[tools]\nz = 1\n")
        // The comment is about the next table, so it stays.
        let noted = "[mcp_servers.brisa]\ncommand = \"/old\"\n\n# about tools\n[tools]\nz = 1\n"
        XCTAssertEqual(try Connector.codex.removing(noted), "\n# about tools\n[tools]\nz = 1\n")
        // A second table with the same name would make the whole file invalid.
        for closed in ["mcp_servers = { a = { command = \"x\" } }\n", "mcp_servers.brisa = { command = \"x\" }\n"] {
            XCTAssertThrowsError(try Connector.codex.adding(closed, program: program), closed)
        }
    }

    // MARK: Chat

    /// Every company says what its key means before the person makes one, and where to get it.
    func testEachCompanySaysWhatItsKeyMeans() throws {
        for item in ChatProvider.allCases {
            XCTAssertTrue(item.terms.hasPrefix(item == .plan ? "Your ChatGPT plan" : item.rawValue), item.terms)
            XCTAssertEqual(item.keyPage == nil, !item.usesKey)
        }
        XCTAssertEqual(ChatProvider.claude.creditPage?.host, "claude.ai")
        XCTAssertNil(ChatProvider.gemini.creditPage)
    }

    /// Only Claude takes a substitute, and only a refusal of it asks again.
    func testASubstituteIsLeftOutWhenItIsRefused() throws {
        let refusal = Data(#"{"error":{"message":"fallbacks: not supported for this model"}}"#.utf8)
        XCTAssertTrue(Chat.refusesSubstitute(.claude, status: 400, data: refusal))
        XCTAssertFalse(Chat.refusesSubstitute(.claude, status: 200, data: refusal))
        XCTAssertFalse(Chat.refusesSubstitute(.openai, status: 400, data: refusal))
        XCTAssertFalse(Chat.refusesSubstitute(.claude, status: 400, data: Data(#"{"error":{"message":"max_tokens"}}"#.utf8)))
        let plain = try Chat.request(.claude, key: "k", model: "claude-family-5-9", instructions: "", messages: [], substitute: false)
        XCTAssertNil(plain.headers["anthropic-beta"])
        XCTAssertFalse(String(decoding: plain.body, as: UTF8.self).contains("fallbacks"))
    }

    func testBrisaAnswersItsOwnHello() async throws {
        let bridge = Bridge(version: "1", tools: [.init("one", title: "One", about: "One") { _ in "1" }, .init("two", title: "Two", about: "Two") { _ in "2" }])
        var lines = [String]()
        for line in Bridge.hello.split(separator: "\n") { if let answer = await bridge.answer(String(line)) { lines.append(answer) } }
        XCTAssertEqual(lines.count, 2, "The notice has no answer")
        XCTAssertEqual(Bridge.tools(in: lines.joined(separator: "\n")), ["one", "two"])
        XCTAssertEqual(Bridge.tools(in: Bridge.hello), [], "An echo is not an answer")
        XCTAssertEqual(Bridge.tools(in: ""), [])
    }

    func testRequestsOfEachProvider() throws {
        let messages = [ChatMessage(mine: true, text: "Hot?"), ChatMessage(mine: false, text: "No."), ChatMessage(mine: true, text: "Sure?")]
        func body(_ provider: ChatProvider, _ model: String) throws -> (Chat.Request, [String: Any]) {
            let request = try Chat.request(
                provider, key: " key-1\n", model: model, effort: provider == .claude && model.contains("-5-") ? .low : nil,
                instructions: "Rules", messages: messages)
            return (request, try XCTUnwrap(JSONSerialization.jsonObject(with: request.body) as? [String: Any]))
        }
        let (claude, first) = try body(.claude, "claude-family-5-9")
        XCTAssertEqual(claude.headers["x-api-key"], "key-1")
        XCTAssertNil(claude.headers["authorization"])
        XCTAssertEqual(first["system"] as? String, "Rules")
        XCTAssertEqual(first["fallbacks"] as? String, "default")
        XCTAssertEqual((first["output_config"] as? [String: String])?["effort"], "low")
        XCTAssertEqual((first["messages"] as? [[String: String]])?.map { $0["role"] }, ["user", "assistant", "user"])
        let (old, second) = try body(.claude, "claude-family-4-9")
        XCTAssertNil(old.headers["anthropic-beta"])
        XCTAssertNil(second["output_config"])
        let (openai, third) = try body(.openai, "m")
        XCTAssertEqual(openai.url.path, "/v1/responses")
        XCTAssertEqual(openai.headers["authorization"], "Bearer key-1")
        XCTAssertEqual(third["store"] as? Bool, false)
        let (gemini, fourth) = try body(.gemini, "m")
        XCTAssertEqual(gemini.url.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(gemini.headers["authorization"], "Bearer key-1")
        // The list of models of Google reads a key only in another header.
        let catalog = try Chat.catalog(.gemini, key: "key-1")
        XCTAssertEqual(catalog.headers["x-goog-api-key"], "key-1")
        XCTAssertNil(catalog.headers["authorization"])
        XCTAssertEqual(try Chat.catalog(.openai, key: "key-1").headers, ["authorization": "Bearer key-1"])
        XCTAssertEqual((fourth["messages"] as? [[String: String]])?.first?["role"], "system")
        XCTAssertThrowsError(try Chat.request(.claude, key: "a b", model: "m", instructions: "", messages: messages))
        XCTAssertThrowsError(try Chat.request(.claude, key: "", model: "m", instructions: "", messages: messages))
        XCTAssertThrowsError(try Chat.request(.plan, key: "k", model: "m", instructions: "", messages: messages))
    }

    func testAnswersAndProblemsOfEachProvider() throws {
        func answer(_ provider: ChatProvider, _ text: String, _ status: Int = 200) throws -> String {
            try Chat.answer(provider, status: status, data: Data(text.utf8))
        }
        XCTAssertEqual(try answer(.claude, #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Fine."}]}"#), "Fine.")
        XCTAssertEqual(try answer(.openai, #"{"output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"Fine."}]}]}"#), "Fine.")
        XCTAssertEqual(try answer(.gemini, #"{"choices":[{"message":{"content":"Fine."}}]}"#), "Fine.")
        XCTAssertThrowsError(try answer(.claude, #"{"stop_reason":"refusal","content":[]}"#))
        XCTAssertThrowsError(try answer(.openai, "{}"))
        XCTAssertThrowsError(try answer(.gemini, #"[{"error":{"message":"bad key"}}]"#, 401)) {
            XCTAssertTrue(($0 as? Chat.Failure)?.text.contains("did not accept the key") == true)
        }
        // The words each company really uses for a wrong key and for an empty account.
        for (provider, status, text) in [
            (ChatProvider.gemini, 400, #"{"error":{"code":400,"message":"Please pass a valid API key","status":"INVALID_ARGUMENT"}}"#),
            (.openai, 401, #"{"error":{"message":"Incorrect API key provided: k.","code":"invalid_api_key"}}"#),
            (.claude, 401, #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#),
        ] {
            XCTAssertThrowsError(try answer(provider, text, status)) {
                XCTAssertTrue(($0 as? Chat.Failure)?.text.contains("did not accept the key") == true, provider.rawValue)
            }
        }
        XCTAssertThrowsError(try answer(.claude, #"{"error":{"message":"Your credit balance is too low"}}"#, 400)) {
            XCTAssertTrue(($0 as? Chat.Failure)?.text.contains("no credit left") == true)
        }
        XCTAssertThrowsError(try answer(.openai, #"{"error":{"message":"No credit"}}"#, 429)) {
            XCTAssertTrue(($0 as? Chat.Failure)?.text.hasSuffix("No credit") == true)
        }
    }

    func testModelsComeFromTheAccount() throws {
        let claude = #"{"data":[{"id":"claude-sonnet-9"},{"id":"claude-opus-9"},{"id":"claude-opus-8"}]}"#
        XCTAssertEqual(try Chat.models(.claude, status: 200, data: Data(claude.utf8)).first.id, "claude-opus-9")
        let openai = #"{"data":[{"id":"gpt-8","created":1},{"id":"gpt-9","created":2},{"id":"gpt-9-2026-11-02","created":3},{"id":"gpt-image-9","created":3},{"id":"whisper","created":4}]}"#
        let list = try Chat.models(.openai, status: 200, data: Data(openai.utf8))
        XCTAssertEqual(list.all.map(\.id), ["gpt-9", "gpt-8"])
        XCTAssertEqual(list.first.name, "GPT-9")
        let gemini = #"{"data":[{"id":"models/gemini-8-flash"},{"id":"models/gemini-9-flash"},{"id":"models/gemini-9-flash-lite"},{"id":"models/text-embedding"}]}"#
        XCTAssertEqual(try Chat.models(.gemini, status: 200, data: Data(gemini.utf8)).first.id, "gemini-9-flash")
        XCTAssertThrowsError(try Chat.models(.claude, status: 401, data: Data()))
        XCTAssertThrowsError(try Chat.models(.openai, status: 200, data: Data()))
        XCTAssertEqual(try Chat.catalog(.claude, key: "k").headers["x-api-key"], "k")
        XCTAssertThrowsError(try Chat.catalog(.plan, key: "k"))
    }

    func testActionsBecomeButtonsAndNothingElse() {
        let read = ChatAction.read("Chrome uses most.\n[[stop: Google Chrome]]\n[[cleanup]]\n[[cleanup]]\n[[erase:/]]\n[[block:127.0.0.1]]")
        XCTAssertEqual(read.actions, [.stop("Google Chrome"), .cleanup])
        XCTAssertEqual(read.text.components(separatedBy: "\n").first, "Chrome uses most.")
        XCTAssertTrue(read.text.contains("[[erase:/]]"), "What is not an action stays as text")
        XCTAssertEqual(ChatAction.read("[[block:https://www.example.com/a]]").actions, [.block("example.com")])
        XCTAssertEqual(ChatAction.read("[[a").text, "[[a")
        XCTAssertEqual(ChatAction.read("[[speed]][[network]][[storage]][[security]]").actions.count, 3)
    }

    func testAnswerOfCodex() throws {
        let lines = """
            {"type":"thread.started","thread_id":"x"}
            {"type":"item.completed","item":{"type":"reasoning","text":"hm"}}
            {"type":"item.completed","item":{"type":"agent_message","text":"Fine."}}
            not json
            {"type":"turn.completed"}
            """
        XCTAssertEqual(try Chat.codexAnswer(lines), "Fine.")
        XCTAssertThrowsError(try Chat.codexAnswer(#"{"type":"turn.failed","error":{"message":"limit"}}"#)) {
            XCTAssertEqual(($0 as? Chat.Failure)?.text, "Codex stopped. limit")
        }
        XCTAssertThrowsError(try Chat.codexAnswer(""))
        // As the tool writes it, version 0.180, without an account.
        XCTAssertThrowsError(try Chat.codexAnswer("", errors: "WARNING: x\nError: Not logged in. Run `codex login` or set CODEX_API_KEY.\n")) {
            XCTAssertTrue(($0 as? Chat.Failure)?.text.contains("signed out") == true)
        }
        XCTAssertThrowsError(try Chat.codexAnswer("", errors: "Error: unexpected argument '--x' found")) {
            XCTAssertEqual(($0 as? Chat.Failure)?.text, "Codex stopped. unexpected argument '--x' found")
        }
        XCTAssertTrue(Chat.codexArguments().contains("read-only"))
        XCTAssertTrue(Chat.transcript("Rules", [ChatMessage(mine: true, text: "Hi")]).hasSuffix("Person: Hi"))
    }

    func testAnswersBecomeReadable() {
        let answer = "## Summary\n\n- **CPU**: fine\n  * inner\n1. First\n```bash\n- kept\n```\n---\n#1 process"
        XCTAssertEqual(
            Chat.readable(answer), "**Summary**\n\n•  **CPU**: fine\n   •  inner\n1. First\n- kept\n\n#1 process")
    }

    func testKnownSitesBringTheirOtherDoors() throws {
        var list = BlockList()
        for site in ["youtube.com", "news.example.co.uk", "x.com", "twitter.com"] { try list.add(site) }
        let hosts = list.hosts
        XCTAssertTrue(Set(["youtu.be", "m.youtube.com", "www.news.example.co.uk", "mobile.twitter.com"]).isSubset(of: hosts))
        XCTAssertEqual(Set(hosts).count, hosts.count, "Each name only once")
        // Everything written by Brisa has to pass the same check as what the person writes.
        for host in hosts {
            var one = BlockList()
            XCTAssertNoThrow(try one.add(host), host)
        }
    }

    // MARK: Speed

    func testSpeedOfTheToolOfMacOS() throws {
        // Numbers read on a real Mac, in the format of the tool.
        let data = Data(#"{"base_rtt":24.98,"dl_throughput":1750810624,"ul_throughput":531993280,"dl_responsiveness":938.1,"ul_responsiveness":270.3}"#.utf8)
        let result = try XCTUnwrap(SpeedResult(data))
        XCTAssertEqual(result.down / 1e6, 1750.8, accuracy: 0.1)
        XCTAssertEqual(result.busy, 270.3)
        XCTAssertTrue(SpeedResult.Use.allCases.allSatisfy(result.suits))
        let slow = SpeedResult(date: Date(), down: 8e6, up: 1e6, latency: 90, busy: nil)
        XCTAssertFalse(SpeedResult.Use.allCases.contains(where: slow.suits))
        XCTAssertNil(SpeedResult(Data("{}".utf8)))
        XCTAssertNil(SpeedResult(Data()))
    }
}
