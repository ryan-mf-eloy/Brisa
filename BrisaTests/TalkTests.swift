import BrisaCore
import XCTest

/// The conversation, its history and who answers. No provider is reached: the answers are written here.
@MainActor
final class TalkTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var suite = ""
    private var store = UserDefaults.standard
    /// The same Keychain for every opening of the app in one test.
    private var vault = Vault.memory()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        suite = "org.brisa.test." + UUID().uuidString
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
        vault = .memory()
    }
    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private var place: URL { Conversations.place(folder.path) }
    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    }
    private func history() -> Conversations { Conversations(folder: place, settings: store) }

    /// OpenAI and Claude, with two models each. The answer says who was asked.
    private func talk(_ history: Conversations? = nil, _ desk: Desk = Desk()) -> Talk {
        Talk(vault: vault, store: store, history: history ?? self.history()) { try await desk.answer($0) }
    }
    private func connected(_ history: Conversations? = nil, _ desk: Desk = Desk()) async -> Talk {
        let talk = talk(history, desk)
        for item in [ChatProvider.openai, .claude] {
            let problem = await talk.connect(item, key: "secret-key")
            XCTAssertNil(problem)
        }
        return talk
    }
    private func ask(_ talk: Talk, _ text: String) async throws {
        talk.ask(text) { "CPU: 50 °C of the readings" }
        try await wait { !talk.busy }
    }
    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), "It did not end in 10 seconds")
    }

    // MARK: Who answers

    func testAnotherProviderAndAnotherModelGoOnWithTheConversation() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        XCTAssertEqual(talk.provider, .claude, "The last one connected answers")
        try await ask(talk, "Hot?")
        talk.use(.openai)
        try await ask(talk, "Sure?")
        talk.choose("gpt-8", for: .openai)
        try await ask(talk, "Really?")
        XCTAssertEqual(talk.messages.map(\.text), ["Hot?", "From claude-opus-9", "Sure?", "From gpt-9", "Really?", "From gpt-8"])
        XCTAssertEqual(
            talk.messages.compactMap(\.author),
            [
                ChatAuthor(.claude, model: "claude-opus-9", name: "Opus 9"), ChatAuthor(.openai, model: "gpt-9", name: "GPT-9"),
                ChatAuthor(.openai, model: "gpt-8", name: "GPT-8"),
            ], "Each answer keeps who gave it")
        let last = await desk.last
        let sent = String(decoding: try XCTUnwrap(last).body, as: UTF8.self)
        XCTAssertTrue(sent.contains("From claude-opus-9"), "The new one receives what the others said")
        XCTAssertEqual(last?.url.host, "api.openai.com")
    }

    func testChoicesOfEachProviderAreRemembered() async throws {
        let first = await connected()
        first.choose("gpt-8", for: .openai)
        first.choose(ChatEffort.high, for: .claude)
        first.use(.openai)
        let later = talk()
        XCTAssertEqual(later.provider, .openai)
        XCTAssertEqual(later.chosen[.openai], "gpt-8")
        XCTAssertEqual(later.chosen[.claude], "claude-opus-9")
        XCTAssertEqual(later.model(.claude)?.name, "Claude Opus 9", "Readable also before the list arrives")
        XCTAssertNil(later.effort(.claude), "Nobody said yet which levels it takes")
        XCTAssertEqual(first.effort(.claude), .high)
        XCTAssertNil(first.effort(.openai), "OpenAI does not say which levels a model takes")
    }

    func testAModelThatIsGoneIsReplacedAndSaid() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        talk.use(.openai)
        // Refused while the list still has it: the person chooses.
        await desk.refuse("gpt-9")
        try await ask(talk, "Hot?")
        XCTAssertEqual(talk.problem, "GPT-9 is not available for your account now. Choose another model.")
        XCTAssertEqual(talk.draft, "Hot?")
        // What was typed while it waited stays too.
        await desk.pause()
        talk.ask("Hot?") { "" }
        talk.draft = "And the fans?"
        await desk.go()
        try await wait { !talk.busy }
        XCTAssertEqual(talk.draft, "Hot?\nAnd the fans?")
        talk.draft = ""
        XCTAssertTrue(talk.messages.isEmpty)
        // Out of the list: another one takes its place, and the screen says which.
        await desk.offer(["gpt-8"])
        try await ask(talk, "Hot?")
        try await wait { talk.notice != nil }
        XCTAssertEqual(talk.notice, "GPT-9 is no longer offered. GPT-8 answers now.")
        XCTAssertEqual(talk.chosen[.openai], "gpt-8")
        try await ask(talk, "Hot?")
        XCTAssertEqual(talk.messages.last?.text, "From gpt-8")
    }

    func testDisconnectingLetsAnotherOneAnswer() async throws {
        let talk = await connected()
        talk.forget(.claude)
        XCTAssertEqual(talk.provider, .openai)
        XCTAssertTrue(talk.answers)
        talk.forget(.openai)
        XCTAssertNil(talk.provider)
        XCTAssertTrue(talk.silent)
        // A new key for one that is there does not take the place of who answers.
        _ = await talk.connect(.openai, key: "k")
        _ = await talk.connect(.claude, key: "k")
        talk.use(.openai)
        _ = await talk.connect(.claude, key: "other")
        XCTAssertEqual(talk.provider, .openai)
    }

    /// As when the key is taken out with Keychain Access. The other company does not receive the question by surprise.
    func testAMissingKeyDoesNotSendTheQuestionToSomebodyElse() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        _ = vault.write("Claude", nil)
        try await ask(talk, "Hot?")
        XCTAssertNil(talk.provider)
        XCTAssertTrue(talk.silent)
        XCTAssertEqual(talk.draft, "Hot?")
        XCTAssertTrue(talk.problem?.contains("no longer in the Keychain") == true, talk.problem ?? "")
        let last = await desk.last
        XCTAssertNil(last, "Nothing was asked")
        // The other one is still there to be chosen, and the question goes on with it.
        XCTAssertFalse(talk.nobody)
        talk.use(.openai)
        XCTAssertFalse(talk.silent)
        try await ask(talk, talk.draft)
        XCTAssertEqual(talk.messages.last?.text, "From gpt-9")
        talk.forget(.openai)
        XCTAssertTrue(talk.nobody)
    }

    /// Not every model takes a substitute for what it declines. The question goes again without it.
    func testAModelWithoutASubstituteStillAnswers() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        await desk.refuseSubstitutes()
        talk.choose("claude-sonnet-9", for: .claude)
        try await ask(talk, "Hot?")
        XCTAssertNil(talk.problem)
        XCTAssertEqual(talk.messages.last?.text, "From claude-sonnet-9")
        let last = await desk.last
        XCTAssertNil(last?.headers["anthropic-beta"])
        XCTAssertFalse(String(decoding: try XCTUnwrap(last).body, as: UTF8.self).contains("fallbacks"))
    }

    /// The check says what is good and what is not, and sends no question.
    func testACheckOfWhatIsConnected() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        await talk.check()
        XCTAssertEqual(Set(talk.proofs.keys), [.openai, .claude])
        XCTAssertTrue(talk.proofs.values.allSatisfy { $0.problem == nil })
        await desk.close()
        _ = vault.write("Claude", nil)
        await talk.check()
        XCTAssertEqual(talk.proofs[.openai]?.problem, "OpenAI does not accept the key any more. Change it.")
        XCTAssertEqual(talk.proofs[.claude]?.problem, "The key is no longer in the Keychain. Add it again.")
        XCTAssertEqual(talk.provider, .claude, "A check changes nobody")
        let last = await desk.last
        XCTAssertNil(last, "No question went")
        talk.forget(.openai)
        XCTAssertNil(talk.proofs[.openai])
    }

    /// Brisa is opened as an assistant does, and says what it offers. These tests run beside the app, not inside it.
    func testTheWayOfTheAssistantsAnswers() async throws {
        let app = Bundle(for: TalkTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("Brisa.app/Contents/MacOS/Brisa").path
        guard FileManager.default.isExecutableFile(atPath: app) else { throw XCTSkip("The app is not beside the tests") }
        let links = Links(home: folder.path, program: app)
        await links.check()
        XCTAssertNil(links.proof, "Nothing is connected")
        await links.set(.claudeApp, true)
        XCTAssertNil(links.problem)
        await links.check()
        XCTAssertNotNil(links.proof)
        XCTAssertNil(links.proof?.problem)
        // The same program also asks macOS about the permissions, one line for each, and ends.
        let answer = await Command.run(app, [Consent.word], environment: Command.plain)
        XCTAssertEqual(answer.status, 0)
        XCTAssertEqual(answer.out.split(separator: "\n").count, 5, answer.out)
        // A copy that is gone, as after the app is moved.
        let gone = Links(home: folder.path, program: "/bin/echo")
        await gone.set(.claudeApp, true)
        await gone.check()
        XCTAssertEqual(gone.proof?.problem, "Brisa did not answer. Quit it, open it again and check once more.")
    }

    // MARK: History

    func testAConversationComesBackWithItsActions() async throws {
        let first = await connected()
        try await ask(first, "Hot?")
        first.history.settle()
        let file = try XCTUnwrap(files().first)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: place.path)[.posixPermissions] as? Int, 0o700)
        let kept = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(kept.contains("secret-key"), "Never the key")
        XCTAssertFalse(kept.contains("of the readings"), "The readings go with the question and are not kept")

        let later = talk()
        await later.history.load()
        XCTAssertEqual(later.history.list.map(\.title), ["Hot?"])
        XCTAssertEqual(later.history.list.first?.authors, [.claude])
        await later.open(try XCTUnwrap(later.history.list.first).id)
        XCTAssertEqual(later.messages.map(\.text), ["Hot?", "From claude-opus-9"])
        XCTAssertEqual(later.messages.last?.actions, [.health])
        // It goes on where it stopped, in the same file, with the key that was kept.
        later.use(.openai)
        try await ask(later, "And now?")
        later.history.settle()
        XCTAssertEqual(files().count, 1)
        let whole = try XCTUnwrap(ConversationStore(place).all().list.first)
        XCTAssertEqual(whole.messages.map(\.text), ["Hot?", "From claude-opus-9", "And now?", "From gpt-9"])
        XCTAssertEqual(whole.authors, [.claude, .openai])
    }

    func testSearchRenameAndDelete() async throws {
        let talk = await connected()
        try await ask(talk, "Is the café network slow?")
        talk.startNew()
        try await ask(talk, "Hot?")
        XCTAssertEqual(talk.history.list.map(\.title), ["Hot?", "Is the café network slow?"])
        XCTAssertEqual(talk.history.find("CAFE slow").map(\.title), ["Is the café network slow?"])
        XCTAssertEqual(talk.history.find("claude-opus-9").count, 2, "The answers count too")
        XCTAssertTrue(talk.history.find("nothing like it").isEmpty)
        let hot = talk.current.id
        talk.rename(hot, "  A hot\nMac ")
        XCTAssertEqual(talk.current.title, "A hot Mac")
        try await ask(talk, "Still?")
        talk.history.settle()
        XCTAssertEqual(ConversationStore(place).read(hot)?.title, "A hot Mac", "The name stays when the conversation goes on")
        talk.delete(hot)
        XCTAssertTrue(talk.messages.isEmpty)
        talk.history.settle()
        XCTAssertEqual(ConversationStore(place).all().list.map(\.title), ["Is the café network slow?"])
        talk.deleteAll()
        talk.history.settle()
        XCTAssertTrue(files().isEmpty)
        XCTAssertTrue(talk.history.list.isEmpty)
    }

    func testNothingIsKeptWhenThePersonPrefersSo() async throws {
        let talk = await connected()
        talk.history.keeps = false
        try await ask(talk, "Hot?")
        talk.history.settle()
        XCTAssertEqual(talk.messages.count, 2, "It is still on screen")
        XCTAssertTrue(files().isEmpty)
        XCTAssertTrue(talk.history.list.isEmpty)
        XCTAssertFalse(history().keeps, "Also next time")
    }

    func testDamagedFilesDoNotStopTheHistory() async throws {
        let first = await connected()
        try await ask(first, "Hot?")
        first.history.settle()
        try "{ broken".write(to: place.appendingPathComponent(UUID().uuidString + ".json"), atomically: true, encoding: .utf8)
        let later = talk()
        await later.history.load()
        XCTAssertEqual(later.history.list.count, 1)
        XCTAssertEqual(later.history.damaged, 1)
        // One that breaks after the list was read.
        let line = try XCTUnwrap(later.history.list.first)
        try "".write(to: place.appendingPathComponent(line.id.uuidString + ".json"), atomically: true, encoding: .utf8)
        await later.open(line.id)
        XCTAssertNotNil(later.history.problem)
        XCTAssertTrue(later.messages.isEmpty)
    }

    func testAnAnswerFindsItsConversationAfterThePersonLeaves() async throws {
        let desk = Desk()
        let talk = await connected(nil, desk)
        await desk.pause()
        talk.ask("Hot?") { "" }
        let hot = talk.current.id
        XCTAssertTrue(talk.busy)
        talk.startNew()
        XCTAssertFalse(talk.busy, "The new one is free")
        await talk.open(hot)
        XCTAssertTrue(talk.busy, "And the other still waits")
        talk.startNew()
        await desk.go()
        try await wait { talk.history.list.first?.authors == [.claude] }
        XCTAssertTrue(talk.messages.isEmpty)
        talk.history.settle()
        XCTAssertEqual(ConversationStore(place).read(hot)?.messages.map(\.text), ["Hot?", "From claude-opus-9"])
        // One that is deleted while it waits does not come back.
        await desk.pause()
        talk.ask("Cold?") { "" }
        let cold = talk.current.id
        talk.delete(cold)
        await desk.go()
        try await Task.sleep(for: .milliseconds(300))
        talk.history.settle()
        XCTAssertNil(ConversationStore(place).read(cold))
        XCTAssertEqual(talk.history.list.count, 1)
    }

    /// As when the app closes before the answer.
    func testAQuestionLeftWithoutAnswerGoesBackToTheField() async throws {
        var item = Conversation()
        item.add(ChatMessage(mine: true, text: "Hot?"))
        item.add(ChatMessage(mine: false, text: "No."))
        item.add(ChatMessage(mine: true, text: "Sure?"))
        try ConversationStore(place).save(item)
        let talk = talk()
        await talk.history.load()
        await talk.open(item.id)
        XCTAssertEqual(talk.messages.map(\.text), ["Hot?", "No."])
        XCTAssertEqual(talk.draft, "Sure?")
    }

    // MARK: Codex

    /// A program that answers as Codex does, and refuses one setting, as an older or a newer version may do.
    private func codex() throws -> String {
        let path = folder.appendingPathComponent("codex").path
        let script = #"""
            #!/bin/sh
            here="$(dirname "$0")"
            case "$1" in
              login) echo "Logged in using ChatGPT"; exit 0;;
              debug) echo '{"models":[{"slug":"gpt-9-large","display_name":"GPT-9-Large","visibility":"list","priority":1,"default_reasoning_level":"low","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"}]},{"slug":"gpt-9-small","display_name":"GPT-9-Small","visibility":"list","priority":2,"supported_reasoning_levels":[]}]}'; exit 0;;
            esac
            case "$*" in *features.goals*) echo 'Error: unknown configuration field `features.goals` for -c/--config.' >&2; exit 1;; esac
            echo "$*" > "$here/arguments"; cat > "$here/input"; pwd > "$here/folder"; ls -A > "$here/around"
            echo '{"type":"item.completed","item":{"type":"agent_message","text":"From the plan"}}'
            """#
        try script.write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }
    private func written(_ name: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }

    func testThePlanAnswersWithTheChosenModelAndWithoutHands() async throws {
        let talk = Talk(vault: .memory(), store: store, history: history(), tool: try codex()) { _ in (500, Data()) }
        await talk.look()
        XCTAssertTrue(talk.ready.contains(.plan))
        talk.connectPlan()
        await talk.loadModels(.plan)
        XCTAssertEqual(talk.models[.plan]?.map(\.name), ["GPT-9 Large", "GPT-9 Small"])
        XCTAssertEqual(talk.chosen[.plan], "gpt-9-large", "The one Codex recommends")
        XCTAssertEqual(talk.effort(.plan), .low)
        talk.choose(ChatEffort.high, for: .plan)
        try await ask(talk, "Hot?")
        XCTAssertEqual(talk.messages.last?.text, "From the plan")
        XCTAssertEqual(talk.messages.last?.author, ChatAuthor(.plan, model: "gpt-9-large", name: "GPT-9 Large"))
        let words = try written("arguments")
        XCTAssertTrue(words.contains("--sandbox read-only"))
        XCTAssertTrue(words.contains("features.shell_tool=false"))
        XCTAssertTrue(words.contains("--model gpt-9-large"))
        XCTAssertTrue(words.contains("model_reasoning_effort=\"high\""))
        XCTAssertFalse(words.contains("features.goals"), "What this version does not know is left out")
        XCTAssertTrue(try written("input").contains("Person: Hot?"))
        XCTAssertEqual(try written("around"), "", "An empty folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try written("folder").trimmingCharacters(in: .newlines)), "And gone after")
        // A model without levels takes no level.
        talk.choose("gpt-9-small", for: .plan)
        try await ask(talk, "Sure?")
        XCTAssertFalse(try written("arguments").contains("model_reasoning_effort"))
    }

    func testLeavingThePlanKeepsCodexSignedIn() async throws {
        let talk = Talk(vault: .memory(), store: store, history: history(), tool: try codex()) { _ in (500, Data()) }
        await talk.look()
        talk.connectPlan()
        talk.forget(.plan)
        XCTAssertTrue(talk.silent)
        await talk.look()
        XCTAssertTrue(talk.signedIn)
        XCTAssertFalse(talk.ready.contains(.plan), "It stays off until the person connects it again")
        talk.connectPlan()
        XCTAssertTrue(talk.answers)
    }

    /// The real tool, where it was installed for this. Nobody is signed in for real, so the answer is a refusal.
    func testTheRealCodexAcceptsWhatBrisaAsks() async throws {
        guard let path = ProcessInfo.processInfo.environment["BRISA_CODEX"] else { throw XCTSkip("Only where Codex was installed for it") }
        let talk = Talk(vault: .memory(), store: store, history: history(), tool: path) { _ in (500, Data()) }
        await talk.look()
        XCTAssertTrue(talk.signedIn)
        talk.connectPlan()
        await talk.loadModels(.plan)
        let models = try XCTUnwrap(talk.models[.plan])
        XCTAssertGreaterThan(models.count, 1)
        print("Models of Codex:", models.map { "\($0.name) [\($0.id)] \($0.levels.map(\.rawValue))" })
        talk.choose(ChatEffort.low, for: .plan)
        talk.ask("Hot?") { "" }
        for _ in 0..<2400 where talk.busy { try await Task.sleep(for: .milliseconds(50)) }
        print("Codex said:", talk.problem ?? talk.messages.last?.text ?? "nothing")
        XCTAssertEqual(talk.problem, Chat.Failure.signedOut.text, "The account of this test does not exist")
        XCTAssertFalse(talk.signedIn)
        XCTAssertFalse(talk.problem?.contains("argument") == true || talk.problem?.contains("configuration") == true, talk.problem ?? "")
    }

    // MARK: Privacy

    func testReadingsBringAlertsWithoutNames() {
        let note = AlertNote(kind: .threat, level: .urgent, title: "“invoice.pdf” is dangerous", text: "It is in /Users/someone/Downloads")
        let reader = Reader(
            monitor: Monitor(), heat: HeatMonitor(), network: NetworkMonitor(), health: { ["Battery: 91% of its first capacity"] },
            alerts: { [note] })
        let text = reader.text([.alerts])
        XCTAssertTrue(text.contains("threat, urgent: A threat was found"), text)
        XCTAssertFalse(text.contains("invoice"))
        XCTAssertTrue(reader.text([.health]).contains("- Battery: 91%"))
        XCTAssertFalse(text.contains("/Users/"))
        XCTAssertFalse(reader.text([.machine]).contains("## Alerts"), "What the person leaves out stays out")
        // The same readings for another app, with the question before them.
        let whole = reader.text([.machine, .alerts], question: "Hot?")
        XCTAssertTrue(whole.hasPrefix("Hot?\n"))
        XCTAssertTrue(whole.contains("## This Mac") && whole.contains("A threat was found"))
    }

    func testTheBridgeOffersOnlyToolsThatRead() async throws {
        let bridge = BridgeHost.make()
        let answer = await bridge.answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let object = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(answer).utf8)) as? [String: Any]
        let tools = try XCTUnwrap((object?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(
            tools.compactMap { $0["name"] as? String },
            ["mac_overview", "top_processes", "temperature", "health", "network", "security", "recent_alerts"])
        XCTAssertTrue(tools.allSatisfy { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true })
    }
}

/// Answers in the place of the providers, in the form of each one.
private actor Desk {
    private(set) var last: Chat.Request?
    private var offered = ["gpt-9", "gpt-8"]
    private var refused: String?
    private var paused = false
    private var strict = false
    private var closed = false

    func refuseSubstitutes() { strict = true }
    func close() { closed = true }
    func refuse(_ model: String) { refused = model }
    func offer(_ models: [String]) { offered = models }
    func pause() { paused = true }
    func go() { paused = false }

    func answer(_ request: Chat.Request) async throws -> (Int, Data) {
        let claude = request.url.host == "api.anthropic.com"
        if closed { return (401, Data("{}".utf8)) }
        if request.body.isEmpty {
            if claude {
                return (200, Data(#"{"data":[{"id":"claude-opus-9","display_name":"Claude Opus 9","capabilities":{"effort":{"low":{"supported":true},"high":{"supported":true}}}},{"id":"claude-sonnet-9","display_name":"Claude Sonnet 9"}]}"#.utf8))
            }
            let list = offered.enumerated().map { #"{"id":"\#($1)","created":\#(100 - $0)}"# }
            return (200, Data("{\"data\":[\(list.joined(separator: ","))]}".utf8))
        }
        last = request
        if strict && String(decoding: request.body, as: UTF8.self).contains("fallbacks") {
            return (400, Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"fallbacks: not supported for this model"}}"#.utf8))
        }
        while paused { try await Task.sleep(for: .milliseconds(20)) }
        let model = ((try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any])?["model"] as? String ?? ""
        if model == refused { return (404, Data(#"{"error":{"message":"The model does not exist","code":"model_not_found"}}"#.utf8)) }
        let words = "From \(model)\\n[[health]]"
        return claude
            ? (200, Data("{\"content\":[{\"type\":\"text\",\"text\":\"\(words)\"}]}".utf8))
            : (200, Data("{\"output\":[{\"type\":\"message\",\"content\":[{\"text\":\"\(words)\"}]}]}".utf8))
    }
}
