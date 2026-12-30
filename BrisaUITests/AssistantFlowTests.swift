import XCTest

@MainActor
final class AssistantFlowTests: FlowCase {
    private func any(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any)[name].firstMatch
    }
    private func count(_ query: XCUIElementQuery, _ number: Int) {
        for _ in 0..<60 where query.count != number { usleep(500_000) }
        XCTAssertEqual(query.count, number)
    }
    /// Old conversations, written as Brisa writes them, in the disposable home.
    private func remember(_ home: URL) throws -> URL {
        let folder = home.appendingPathComponent("Library/Application Support/org.brisa.app/Conversations")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let hour = 3600.0
        let past: [(String, Double, [String])] = [
            ("Is my connection set up well?", 26 * hour, ["ChatGPT plan"]),
            ("What is taking up my disk?", 50 * hour, ["Claude", "ChatGPT plan"]),
            ("Is this heat normal while I export a video?", 24 * 12 * hour, ["Gemini"]),
            ("What can I clean safely?", 24 * 45 * hour, ["Claude"]),
        ]
        for (title, ago, authors) in past {
            let id = UUID().uuidString
            let time = Date().timeIntervalSince1970 - ago
            var messages: [[String: Any]] = [["id": UUID().uuidString, "mine": true, "text": title, "date": time]]
            for author in authors {
                messages.append([
                    "id": UUID().uuidString, "mine": false, "text": "An answer kept by a test.", "date": time + 5, "actions": ["storage"],
                    "author": ["provider": author, "model": "example", "name": "Example"],
                ])
            }
            let item: [String: Any] = ["id": id, "title": title, "created": time, "updated": time + 5, "messages": messages]
            try JSONSerialization.data(withJSONObject: item).write(to: folder.appendingPathComponent(id + ".json"))
        }
        return folder
    }

    /// One list for everything, one conversation with two providers, and a history that comes back.
    func testConnectAndChat() throws {
        let home = try temporaryHome()
        let settings = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let folder = try remember(home)
        var app = launch(home, chat: true)
        app.buttons["nav-sparkles"].click()
        // The parts of a screen move while they arrive, and a click made by a machine is faster than that.
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["What can I clean safely?"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "73-chat")

        // Connections: each line says what it gives, and none says two things.
        app.buttons["Connections"].firstMatch.click()
        XCTAssertTrue(app.buttons["connect-claudeApp"].waitForExistence(timeout: 5))
        app.buttons["connect-claudeApp"].click()
        XCTAssertTrue(app.buttons["Disconnect Claude app"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["use-plan"].exists, "The one that answers has nothing to be used again")
        XCTAssertTrue(app.buttons["use-claude"].exists)
        // The check opens Brisa as the Claude app would, and asks the ones that answer here.
        app.buttons["check-all"].click()
        count(app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Checked at' OR label CONTAINS 'Checked at'")), 3)
        sleep(1)
        capture(app, "72-connect")
        XCTAssertTrue(try String(contentsOf: settings, encoding: .utf8).contains("\"brisa\""))
        app.buttons["connect-claudeApp"].click()
        XCTAssertTrue(app.buttons["Connect Claude app"].waitForExistence(timeout: 5))
        XCTAssertFalse(try String(contentsOf: settings, encoding: .utf8).contains("\"brisa\""))
        app.buttons["use-claude"].click()
        XCTAssertTrue(app.buttons["use-plan"].waitForExistence(timeout: 5))
        app.buttons["use-plan"].click()
        XCTAssertTrue(app.buttons["use-claude"].waitForExistence(timeout: 5))
        app.buttons["go-chat"].click()

        // The first answer, and what goes with a question.
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["chat-slow"].click()
        XCTAssertTrue(app.buttons["Find what can go"].waitForExistence(timeout: 20))
        app.buttons["chat-readings"].click()
        sleep(1)
        capture(app, "75-chat-readings")
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)

        // Another provider and another model in the middle of the conversation.
        let who = app.buttons["chat-who"].firstMatch
        XCTAssertEqual(who.value as? String, "ChatGPT plan · Example Large")
        who.click()
        XCTAssertTrue(app.buttons["model-example-small"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "84-chat-who")
        // The list of a real plan does not fit. The last one is chosen as any other.
        app.popovers.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -600)
        sleep(1)
        app.buttons["model-example-old-7"].click()
        XCTAssertTrue(app.buttons["model-example-old-7"].waitForNonExistence(timeout: 5), "Choosing closes the list")
        XCTAssertEqual(who.value as? String, "ChatGPT plan · Example Old 7")
        // It opens where the chosen one is.
        who.click()
        XCTAssertTrue(app.buttons["model-example-old-7"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.buttons["model-example-old-7"].isHittable)
        app.buttons["who-claude"].click()
        XCTAssertTrue(app.buttons["model-sample-two"].waitForExistence(timeout: 5))
        app.buttons["model-sample-two"].click()
        XCTAssertTrue(app.buttons["model-sample-two"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(who.value as? String, "Claude · Sample Two")
        let answers = app.buttons.matching(NSPredicate(format: "label == 'Copy the answer'"))
        XCTAssertEqual(answers.count, 1)
        // Written by hand and sent with Return.
        any(app, "chat-field").click()
        app.typeText("And the battery?\r")
        XCTAssertTrue(app.buttons["See battery and disks"].waitForExistence(timeout: 20))
        XCTAssertEqual(answers.count, 2)
        sleep(1)
        capture(app, "74-chat-answer")
        XCTAssertTrue(any(app, "chat-author").exists)

        // One that is not connected is there too, and is connected without leaving the conversation.
        who.click()
        XCTAssertTrue(app.buttons["who-gemini"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["who-gemini"].value as? String, "not connected")
        app.buttons["who-gemini"].click()
        let field = app.secureTextFields["chat-key-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(who.value as? String, "Claude · Sample Two", "Looking changes nobody")
        field.click()
        app.typeText("wrong\r")
        XCTAssertTrue(app.descendants(matching: .any)["key-problem"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "79-chat-key")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        app.typeText("test-key\r")
        XCTAssertTrue(app.buttons["model-gemini-trial-two"].waitForExistence(timeout: 5), "Its models take the place of the field")
        XCTAssertEqual(who.value as? String, "Gemini · Trial One")
        app.buttons["model-gemini-trial-two"].click()
        XCTAssertTrue(app.buttons["model-gemini-trial-two"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(who.value as? String, "Gemini · Trial Two")
        any(app, "chat-field").click()
        app.typeText("And the disk?\r")
        count(answers, 3)
        let signed = NSPredicate(format: "identifier == 'chat-author' AND (label CONTAINS 'Trial Two' OR value CONTAINS 'Trial Two')")
        XCTAssertTrue(app.descendants(matching: .any).matching(signed).firstMatch.exists, "Each answer says who gave it")

        // The newer screens in the smallest window.
        shrink(app)
        capture(app, "80-chat-small")
        app.buttons["Connections"].firstMatch.click()
        sleep(1)
        capture(app, "81-connect-small")
        app.terminate()

        // It comes back after the app closes, with who answered.
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.count, 5)
        app = launch(home, chat: true)
        app.buttons["nav-sparkles"].click()
        // The welcome has a button with the same words.
        let kept = app.buttons.matching(identifier: "conversation").matching(NSPredicate(format: "label == 'What is slowing down my Mac?'")).firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "conversation").count, 5)
        sleep(1)
        kept.click()
        XCTAssertTrue(app.buttons["See battery and disks"].waitForExistence(timeout: 5), "The suggestions survive")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Copy the answer'")).count, 3)
        sleep(1)
        capture(app, "85-chat-history")

        // The same question for the app the person already uses. Only copied here, so that no browser opens.
        any(app, "chat-elsewhere").click()
        app.menuItems["Only copy the question and the readings"].firstMatch.click()
        XCTAssertTrue(any(app, "chat-told").waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "88-ask-elsewhere")

        // Search, rename and delete.
        app.textFields["Search"].firstMatch.click()
        app.typeText("video")
        sleep(1)
        XCTAssertEqual(app.buttons.matching(identifier: "conversation").count, 1)
        capture(app, "86-history-search")
        app.buttons.matching(identifier: "conversation").firstMatch.rightClick()
        app.menuItems["Rename…"].firstMatch.click()
        let name = app.sheets.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Heat of the video")
        app.sheets.buttons["Rename"].click()
        XCTAssertTrue(app.buttons["Heat of the video"].waitForExistence(timeout: 5))
        app.buttons["Heat of the video"].firstMatch.rightClick()
        app.menuItems["Delete…"].firstMatch.click()
        XCTAssertTrue(app.sheets.buttons["Delete"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "87-history-delete")
        app.sheets.buttons["Delete"].click()
        app.buttons["Clear search"].click()
        sleep(1)
        XCTAssertEqual(app.buttons.matching(identifier: "conversation").count, 4)
        app.buttons["chat-history"].click()
        sleep(1)
        XCTAssertEqual(app.buttons.matching(identifier: "conversation").count, 0, "The history can be hidden")
        app.buttons["chat-history"].click()
        XCTAssertTrue(app.buttons.matching(identifier: "conversation").firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.count, 4)
    }

    /// The first time, before anybody answers: the question still has a way out.
    func testBeforeAnyProvider() throws {
        let app = launch(try temporaryHome())
        app.buttons["nav-sparkles"].click()
        XCTAssertTrue(app.buttons["chat-connect"].waitForExistence(timeout: 5), "Without a provider the chat asks for one")
        XCTAssertTrue(app.buttons["send-claude"].exists)
        XCTAssertFalse(app.buttons["chat-send"].exists)
        app.buttons["chat-slow"].click()
        XCTAssertEqual(any(app, "chat-field").value as? String, "What is slowing down my Mac?")
        sleep(1)
        capture(app, "44-chat-setup")
        app.buttons["chat-readings"].click()
        sleep(3)
        capture(app, "40-assistant")
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
        app.buttons["chat-connect"].click()
        XCTAssertTrue(app.buttons["chat-key-claude"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "41-connections-empty")
        app.buttons["chat-key-claude"].click()
        XCTAssertTrue(any(app, "chat-key-field").waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "45-connections-key")
        app.buttons["chat-key-claude"].click()
        app.buttons["settings"].click()
        XCTAssertTrue(app.buttons["review-permissions"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "42-settings")
        app.buttons["review-permissions"].click()
        XCTAssertTrue(app.buttons["permissions-done"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "76-permissions")
        app.buttons["permissions-done"].click()
        app.buttons["Chat"].firstMatch.click()
        shrink(app)
        capture(app, "43-assistant-small")
        app.terminate()
    }

    /// From another screen the question arrives written, with and without a provider.
    func testAskFromAnotherScreen() throws {
        let home = try temporaryHome()
        for ready in [false, true] {
            let app = launch(home, chat: ready)
            app.buttons["nav-network"].click()
            XCTAssertTrue(app.buttons["ask-network"].waitForExistence(timeout: 5))
            sleep(1)
            app.buttons["ask-network"].click()
            XCTAssertTrue(any(app, "chat-field").waitForExistence(timeout: 5))
            XCTAssertEqual(any(app, "chat-field").value as? String, "Is my connection set up well?")
            XCTAssertEqual(app.buttons["chat-send"].exists, ready)
            XCTAssertEqual(app.buttons["send-chatgpt"].exists, !ready)
            app.terminate()
        }
    }

    /// Old conversations can be read when nobody answers any more, and the way back is on screen.
    func testHistoryWithoutAnyProvider() throws {
        let home = try temporaryHome()
        _ = try remember(home)
        let app = launch(home)
        app.buttons["nav-sparkles"].click()
        let old = app.buttons.matching(identifier: "conversation").matching(NSPredicate(format: "label == 'What is taking up my disk?'")).firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        sleep(1)
        old.click()
        XCTAssertTrue(app.buttons["See storage"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat-connect"].exists)
        XCTAssertTrue(app.buttons["send-gemini"].exists)
        sleep(1)
        capture(app, "89-history-silent")
        any(app, "history-options").click()
        app.menuItems["Delete all…"].firstMatch.click()
        XCTAssertTrue(app.sheets.buttons["Delete all"].waitForExistence(timeout: 5))
        app.sheets.buttons["Delete all"].click()
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chat-history"].exists)
        app.terminate()
    }
}
