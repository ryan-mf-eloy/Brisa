import XCTest

@MainActor
final class AssistantFlowTests: FlowCase {
    /// One click for an assistant, and a chat with an answer written for the test.
    func testConnectAndChat() throws {
        let home = try temporaryHome()
        let settings = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let app = launch(home, chat: true)
        let window = app.windows.firstMatch
        app.buttons["nav-sparkles"].click()
        // The parts of a screen move while they arrive, and a click made by a machine is faster than that.
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Connect"].firstMatch.click()
        XCTAssertTrue(app.buttons["connect-claudeApp"].waitForExistence(timeout: 5))
        app.buttons["connect-claudeApp"].click()
        XCTAssertTrue(app.buttons["Disconnect Claude app"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "72-connect")
        XCTAssertTrue(try String(contentsOf: settings, encoding: .utf8).contains("\"brisa\""))
        app.buttons["connect-claudeApp"].click()
        XCTAssertTrue(app.buttons["Connect Claude app"].waitForExistence(timeout: 5))
        XCTAssertFalse(try String(contentsOf: settings, encoding: .utf8).contains("\"brisa\""))

        app.buttons["Chat"].click()
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "73-chat")
        app.buttons["chat-slow"].click()
        XCTAssertTrue(app.buttons["Find what can go"].waitForExistence(timeout: 20))
        sleep(1)
        capture(app, "74-chat-answer")
        app.buttons["chat-readings"].click()
        sleep(1)
        capture(app, "75-chat-readings")
        app.typeKey(.escape, modifierFlags: [])
        // Written by hand and sent with Return.
        let answers = app.buttons.matching(NSPredicate(format: "label == 'Copy the answer'"))
        XCTAssertEqual(answers.count, 1)
        window.descendants(matching: .any)["chat-field"].firstMatch.click()
        app.typeText("And the disk?\r")
        sleep(4)
        XCTAssertEqual(answers.count, 2)
        app.buttons["settings"].click()
        XCTAssertTrue(app.buttons["review-permissions"].waitForExistence(timeout: 5))
        app.buttons["review-permissions"].click()
        XCTAssertTrue(app.buttons["permissions-done"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "76-permissions")
        app.buttons["permissions-done"].click()
        // The newer screens in the smallest window.
        shrink(app)
        capture(app, "80-chat-small")
        app.buttons["Connect"].firstMatch.click()
        sleep(1)
        capture(app, "81-connect-small")
        app.terminate()
    }

    /// The first time, before anybody answers.
    func testBeforeAnyProvider() throws {
        let app = launch(try temporaryHome())
        app.buttons["nav-sparkles"].click()
        XCTAssertTrue(app.buttons["chat-key-claude"].waitForExistence(timeout: 5), "Without a key the chat asks who answers")
        sleep(1)
        capture(app, "44-chat-setup")
        app.buttons["Other apps"].click()
        XCTAssertTrue(app.buttons["send-claude"].waitForExistence(timeout: 5))
        sleep(4)
        capture(app, "40-assistant")
        app.buttons["topic-network"].click()
        sleep(3)
        capture(app, "41-assistant-network")
        app.buttons["settings"].click()
        sleep(1)
        capture(app, "42-settings")
        app.typeKey(.escape, modifierFlags: [])
        shrink(app)
        capture(app, "43-assistant-small")
        app.terminate()
    }
}
