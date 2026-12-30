import XCTest

@testable import BrisaCore

final class ConversationTests: XCTestCase {
    private let fm = FileManager.default
    private func folder() throws -> URL {
        let place = fm.temporaryDirectory.appendingPathComponent("Brisa-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: place) }
        return place
    }
    private func rights(_ url: URL) throws -> Int? {
        try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
    private func talk(_ question: String, _ answer: String = "Fine.", at time: Double = 1000) -> Conversation {
        var item = Conversation(now: Date(timeIntervalSince1970: time))
        item.add(ChatMessage(mine: true, text: question, date: Date(timeIntervalSince1970: time)))
        item.add(
            ChatMessage(
                mine: false, text: answer, actions: [.stop("Google Chrome"), .health, .block("example.com")],
                author: ChatAuthor(.claude, model: "claude-opus-9", name: "Claude Opus 9"), date: Date(timeIntervalSince1970: time + 1)))
        return item
    }

    // MARK: One conversation

    func testTitleComesFromTheFirstQuestion() {
        var item = Conversation()
        item.add(ChatMessage(mine: true, text: "  Why is it\n so   slow? "))
        XCTAssertEqual(item.title, "Why is it so slow?")
        item.add(ChatMessage(mine: false, text: "Because."))
        item.add(ChatMessage(mine: true, text: "And now?"))
        XCTAssertEqual(item.title, "Why is it so slow?")
        item.rename("   ")
        XCTAssertEqual(item.title, "Why is it so slow?", "A name with nothing in it changes nothing")
        item.rename("Slow\nMac")
        XCTAssertEqual(item.title, "Slow Mac")
        XCTAssertEqual(Conversation.title("word " + String(repeating: "x", count: 100)), "word…")
        XCTAssertEqual(Conversation.title(String(repeating: "x", count: 100)).count, 61)
    }

    func testAQuestionWithoutAnswerGoesBackToTheField() {
        var item = talk("Hot?")
        XCTAssertNil(item.takeBack())
        item.add(ChatMessage(mine: true, text: "Sure?"))
        XCTAssertEqual(item.takeBack(), "Sure?")
        XCTAssertEqual(item.messages.count, 2)
        var new = Conversation()
        new.add(ChatMessage(mine: true, text: "Hot?"))
        XCTAssertEqual(new.takeBack(), "Hot?")
        XCTAssertEqual(new.title, "")
        XCTAssertTrue(new.messages.isEmpty)
    }

    func testEachAnswerKeepsWhoGaveIt() {
        var item = talk("Hot?")
        item.add(ChatMessage(mine: true, text: "And you?"))
        item.add(ChatMessage(mine: false, text: "Yes.", author: ChatAuthor(.plan, model: "gpt-9", name: "GPT-9")))
        XCTAssertEqual(item.authors, [.claude, .plan])
    }

    // MARK: On disk

    func testConversationsSurviveInAPrivateFolder() throws {
        let place = try folder().appendingPathComponent("Private/Conversations")
        let store = ConversationStore(place)
        XCTAssertEqual(store.all().list, [])
        let old = talk("Old?", at: 1000)
        let new = talk("New?", at: 2000)
        try store.save(new)
        try store.save(old)
        XCTAssertEqual(try rights(place), 0o700)
        for name in try fm.contentsOfDirectory(atPath: place.path) {
            XCTAssertEqual(try rights(place.appendingPathComponent(name)), 0o600, name)
        }
        let read = store.all()
        XCTAssertEqual(read.list, [new, old], "The most recent first, with everything that was in them")
        XCTAssertEqual(read.list.first?.messages.last?.actions, [.stop("Google Chrome"), .health, .block("example.com")])
        XCTAssertEqual(read.damaged, 0)
        var longer = old
        longer.add(ChatMessage(mine: true, text: "Again?", date: Date(timeIntervalSince1970: 3000)))
        try store.save(longer)
        XCTAssertEqual(store.all().list, [longer, new])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path).count, 2, "Nothing is left beside the files")
    }

    func testAFolderOpenToOthersIsClosedAgain() throws {
        let place = try folder()
        try fm.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        try ConversationStore(place).save(talk("Hot?"))
        XCTAssertEqual(try rights(place), 0o700)
    }

    func testDamagedFilesAreCountedAndLeftAlone() throws {
        let place = try folder()
        let store = ConversationStore(place)
        let good = talk("Hot?")
        try store.save(good)
        func put(_ name: String, _ text: String) throws { try text.write(to: place.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        let whole = try String(contentsOf: place.appendingPathComponent(good.id.uuidString + ".json"), encoding: .utf8)
        try put(UUID().uuidString + ".json", String(whole.prefix(60)))
        try put(UUID().uuidString + ".json", "")
        try put(UUID().uuidString + ".json", whole)
        try put("notes.txt", "mine")
        try fm.createSymbolicLink(
            at: place.appendingPathComponent(UUID().uuidString + ".json"), withDestinationURL: place.appendingPathComponent("notes.txt"))
        let read = store.all()
        XCTAssertEqual(read.list, [good])
        XCTAssertEqual(read.damaged, 4, "Cut, empty, with the name of another one, and a link")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path).count, 6)
        try store.removeAll()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: place.path), ["notes.txt"], "Only conversations go")
        XCTAssertEqual(try String(contentsOf: place.appendingPathComponent("notes.txt"), encoding: .utf8), "mine")
    }

    func testAnswersFromANewerBrisaCanStillBeRead() throws {
        let text = """
            {"id":"7B1E4C0A-0000-4000-8000-000000000001","title":"Hot?","created":1,"updated":2,"later":true,"messages":[
            {"id":"7B1E4C0A-0000-4000-8000-000000000002","mine":false,"text":"Fine.","date":2,"actions":["cleanup","fly:moon"],
            "author":{"provider":"Another","model":"x","name":"X"}}]}
            """
        let place = try folder()
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        try text.write(to: place.appendingPathComponent("7B1E4C0A-0000-4000-8000-000000000001.json"), atomically: true, encoding: .utf8)
        let message = try XCTUnwrap(ConversationStore(place).all().list.first?.messages.first)
        XCTAssertEqual(message.text, "Fine.")
        XCTAssertEqual(message.actions, [.cleanup])
        XCTAssertNil(message.author)
    }

    func testRemovingOneLeavesTheOthers() throws {
        let store = ConversationStore(try folder())
        let (one, two) = (talk("One?"), talk("Two?"))
        try store.save(one)
        try store.save(two)
        try store.remove(one.id)
        try store.remove(one.id)
        XCTAssertEqual(store.all().list, [two])
        XCTAssertNil(store.read(one.id))
    }

    func testALinkInPlaceOfTheFolderIsRefused() throws {
        let place = try folder()
        let other = place.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let link = place.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        let store = ConversationStore(link)
        XCTAssertThrowsError(try store.save(talk("Hot?")))
        XCTAssertEqual(store.all().list, [])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: other.path), [])
    }

    // MARK: Models

    func testNamesOfModelsForPeople() {
        for (id, name) in [
            ("gpt-9.1-star", "GPT-9.1 Star"), ("GPT-9.1-Star", "GPT-9.1 Star"), ("GPT-9.1 Moon", "GPT-9.1 Moon"), ("gpt-9o-mini", "GPT-9o Mini"),
            ("gpt-9", "GPT-9"), ("gemini-9-flash", "Gemini 9 Flash"),
            ("claude-opus-9-1", "Claude Opus 9.1"), ("odd", "Odd"), ("", ""),
        ] {
            XCTAssertEqual(ChatModel.readable(id), name)
        }
        XCTAssertEqual(ChatModel(id: "claude-opus-9", name: "Claude Opus 9").short(.claude), "Opus 9")
        XCTAssertEqual(ChatModel(id: "gpt-9").short(.plan), "GPT-9")
        XCTAssertEqual(ChatModel(id: "gemini", name: "Gemini").short(.gemini), "Gemini")
    }

    /// The form in which Codex 0.180 writes its list, with only the fields that matter here.
    func testModelsOfThePlanComeFromCodex() {
        let text = #"""
            {"models":[
            {"slug":"gpt-9-small","display_name":"GPT-9-Small","description":"Quick.","default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"}],"visibility":"list","priority":8},
            {"slug":"gpt-9-large","display_name":"GPT-9-Large","description":"Best.","default_reasoning_level":"xhigh","supported_reasoning_levels":[{"effort":"low"},{"effort":"medium"},{"effort":"high"},{"effort":"xhigh"}],"visibility":"list","priority":1},
            {"slug":"review","display_name":"Review","visibility":"hide","priority":0}]}
            """#
        let list = Chat.codexModels(text)
        XCTAssertEqual(list.map(\.id), ["gpt-9-large", "gpt-9-small"])
        XCTAssertEqual(list.map(\.name), ["GPT-9 Large", "GPT-9 Small"])
        XCTAssertEqual(list.first?.levels, [.low, .medium, .high])
        XCTAssertNil(list.first?.usual, "A level that is not offered here is left to Codex")
        XCTAssertEqual(list.last?.usual, .medium)
        XCTAssertEqual(Chat.codexModels("error: unrecognized subcommand"), [])
    }

    func testModelsOfAKeyBringTheirNamesAndLevels() throws {
        let claude = #"""
            {"data":[{"id":"claude-sonnet-9","display_name":"Claude Sonnet 9","lifecycle":"active","capabilities":{"effort":{"supported":true,"low":{"supported":true},"medium":{"supported":true},"high":{"supported":true},"xhigh":null}}},
            {"id":"claude-opus-9","display_name":"Claude Opus 9","capabilities":{"effort":{"supported":false,"low":{"supported":false}}}},
            {"id":"claude-opus-3","lifecycle":"retired"}],"has_more":false}
            """#
        let list = try Chat.models(.claude, status: 200, data: Data(claude.utf8))
        XCTAssertEqual(list.all.map(\.name), ["Claude Sonnet 9", "Claude Opus 9"])
        XCTAssertEqual(list.first.id, "claude-opus-9")
        XCTAssertEqual(list.all.first?.levels, [.low, .medium, .high])
        XCTAssertEqual(list.all.first?.usual, .low)
        XCTAssertEqual(list.first.levels, [])
        let gemini = #"""
            {"models":[{"name":"models/gemini-9-flash","displayName":"Gemini 9 Flash","supportedGenerationMethods":["generateContent","countTokens"]},
            {"name":"models/gemini-9-flash-live","displayName":"Live","supportedGenerationMethods":["bidiGenerateContent"]},
            {"name":"models/gemini-nano-banana-9","displayName":"Nano Banana 9","supportedGenerationMethods":["generateContent"]},
            {"name":"models/gemini-9-pro","displayName":"Gemini 9 Pro","supportedGenerationMethods":["generateContent"]}]}
            """#
        let google = try Chat.models(.gemini, status: 200, data: Data(gemini.utf8))
        XCTAssertEqual(google.all.map(\.name), ["Gemini 9 Pro", "Gemini 9 Flash"])
        XCTAssertEqual(google.first.id, "gemini-9-flash")
        let openai = #"{"data":[{"id":"gpt-9-pro","created":9},{"id":"gpt-9-mini","created":8},{"id":"gpt-9","created":7}]}"#
        XCTAssertEqual(try Chat.models(.openai, status: 200, data: Data(openai.utf8)).first.id, "gpt-9", "Neither the most expensive nor the smallest")
    }

    func testAModelThatIsGoneHasItsOwnProblem() {
        func cause(_ provider: ChatProvider, _ status: Int, _ text: String) -> Chat.Failure.Cause? {
            do { _ = try Chat.answer(provider, status: status, data: Data(text.utf8)) } catch { return (error as? Chat.Failure)?.cause }
            return nil
        }
        XCTAssertEqual(cause(.openai, 404, #"{"error":{"message":"The model `gpt-9` does not exist or you do not have access to it.","code":"model_not_found"}}"#), .model)
        XCTAssertEqual(cause(.openai, 403, #"{"error":{"message":"Project `p` does not have access to model `gpt-9`","code":"model_not_found"}}"#), .model)
        XCTAssertEqual(cause(.claude, 404, #"{"error":{"type":"not_found_error","message":"model: claude-x"}}"#), .model)
        XCTAssertEqual(cause(.gemini, 404, #"[{"error":{"code":404,"message":"models/x is not found"}}]"#), .model)
        XCTAssertEqual(cause(.openai, 403, #"{"error":{"message":"No"}}"#), .key)
        XCTAssertEqual(cause(.openai, 429, #"{"error":{"message":"No"}}"#), .other)
        // As Codex 0.180 writes them.
        for text in [
            #"{"type":"turn.failed","error":{"message":"{\"detail\": \"The 'gpt-9' model is not supported when using Codex with a ChatGPT account.\"}"}}"#,
            #"{"type":"turn.failed","error":{"message":"The model `gpt-9` does not exist or you do not have access to it."}}"#,
        ] {
            XCTAssertThrowsError(try Chat.codexAnswer(text)) { XCTAssertEqual(($0 as? Chat.Failure)?.cause, .model) }
        }
        // Read on a Mac with a sign-in that had ended.
        let ended = "Your access token could not be refreshed. Please log out and sign in again."
        XCTAssertThrowsError(try Chat.codexAnswer("{\"type\":\"turn.failed\",\"error\":{\"message\":\"\(ended)\"}}")) {
            XCTAssertEqual(($0 as? Chat.Failure)?.cause, .signedOut)
        }
        XCTAssertThrowsError(try Chat.codexAnswer(#"{"type":"turn.failed","error":{"message":"You’ve hit your usage limit."}}"#)) {
            XCTAssertEqual(($0 as? Chat.Failure)?.text, "Codex stopped. You’ve hit your usage limit.")
        }
    }

    func testCodexRunsWithoutHandsAndWithTheChosenModel() {
        let plain = Chat.codexArguments()
        XCTAssertFalse(plain.contains("--model"))
        XCTAssertEqual(plain.last, "-")
        let chosen = Chat.codexArguments(model: "gpt-9", effort: .high)
        XCTAssertEqual(chosen.firstIndex(of: "gpt-9"), chosen.firstIndex(of: "--model").map { $0 + 1 })
        XCTAssertTrue(chosen.contains("model_reasoning_effort=\"high\""))
        // As version 0.180 refuses a setting that it does not know.
        let refusal = "Error: unknown configuration field `features.apps` for -c/--config. Use a dedicated flag or set the key in config.toml."
        XCTAssertEqual(Chat.codexStrange(refusal), ["features.apps"])
        XCTAssertNil(Chat.codexStrange(refusal, without: ["features.apps"]), "Never the same one twice")
        XCTAssertFalse(Chat.codexArguments(without: ["features.apps"]).contains("features.apps=false"))
        XCTAssertNil(Chat.codexStrange(refusal.replacingOccurrences(of: "features.apps", with: "features.shell_tool")))
        // As version 0.125 does it.
        let older = "Error loading config.toml: invalid type: boolean `false`, expected struct AgentRoleToml"
        XCTAssertEqual(Chat.codexStrange(older), ["agents.enabled"])
        let bare = Set(Chat.codexExtras.map(\.key))
        XCTAssertEqual(Chat.codexStrange(older, without: ["agents.enabled"]), bare)
        XCTAssertNil(Chat.codexStrange(older, without: bare))
        XCTAssertTrue(Chat.codexArguments(without: bare.union(["features.shell_tool"])).contains("features.shell_tool=false"), "It never gets a shell")
        XCTAssertNil(Chat.codexStrange("Error: other"))
    }

    // MARK: Readings

    func testAlertsGoWithoutNamesOrPlaces() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func note(_ title: String, _ ago: Double, _ kind: AlertKind = .heat) -> AlertNote {
            AlertNote(kind: kind, level: .warning, title: title, text: "/Users/ana/secret", date: now - ago)
        }
        let lines = Briefing.alerts(
            [
                note("Your Mac is hot", 30), note("“invoice.pdf” is not safe", 7200, .threat), note("youtube.com is still open", 90_000, .block),
                note("Old", 9 * 86_400), note("Threat in Maria Souza - divorce", 60, .threat),
                note("Films of Ana is failing", 86_400 * 4, .drive),
                note("10.0.0.7 did not answer", 86_400 * 3, .connection),
            ], now: now)
        XCTAssertEqual(
            lines,
            [
                "Now, heat, warning: Your Mac is hot", "1 minute ago, threat, warning: Something in Security deserves a look",
                "2 hours ago, threat, warning: Something in Security deserves a look",
                "25 hours ago, block, warning: Something that was blocked opens again", "3 days ago, connection, warning: … did not answer",
                "4 days ago, drive, warning: A disk is wearing out",
            ])
        XCTAssertEqual(Briefing.alerts((0..<30).map { note("x", Double($0)) }, now: now).count, 10)
        XCTAssertEqual(Briefing.unnamed("Battery at 9.5% and 1.2 GB free. Save now."), "Battery at 9.5% and 1.2 GB free. Save now.")
    }
}
