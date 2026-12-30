import XCTest

@MainActor
final class BlockFlowTests: FlowCase {
    private func type(_ text: String, in app: XCUIApplication) {
        app.textFields["block-field"].click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text + "\r")
    }
    private func truth(_ app: XCUIApplication, _ text: String) -> Bool {
        let line = app.windows.firstMatch.staticTexts["block-truth"]
        let there = NSPredicate(format: "value == %@ OR label == %@", text, text)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: there, object: line)], timeout: 15) == .completed
    }

    /// Blocking on copies of the files of the system.
    func testBlockingAListInOneStep() throws {
        let home = try temporaryHome()
        let hosts = home.appendingPathComponent("hosts")
        try "127.0.0.1 localhost\n".write(to: hosts, atomically: true, encoding: .utf8)
        let app = launch(home)
        app.buttons["nav-network"].click()
        app.buttons["Block"].firstMatch.click()
        XCTAssertTrue(app.buttons["block-add"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "70-block-empty")
        let window = app.windows.firstMatch
        type("127.0.0.1", in: app)
        XCTAssertTrue(window.descendants(matching: .any)["block-problem"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), "127.0.0.1 localhost\n")
        type("https://www.example.com/page, 203.0.113.0/24", in: app)
        XCTAssertTrue(truth(app, "Nothing gets through"))
        XCTAssertFalse(window.descendants(matching: .any)["block-problem"].firstMatch.exists)
        let text = try String(contentsOf: hosts, encoding: .utf8)
        XCTAssertTrue(text.contains("0.0.0.0 www.example.com"))
        XCTAssertTrue(text.hasPrefix("127.0.0.1 localhost\n"))

        // With a limit of time.
        window.descendants(matching: .any)["block-span"].firstMatch.click()
        app.menuItems["For 1 hour"].firstMatch.click()
        type("youtube.com", in: app)
        XCTAssertTrue(app.buttons["Unblock youtube.com"].waitForExistence(timeout: 10))
        XCTAssertTrue(truth(app, "Nothing gets through"))
        XCTAssertTrue(window.staticTexts.containing(NSPredicate(format: "value BEGINSWITH 'Until ' OR label BEGINSWITH 'Until '")).firstMatch.exists)
        sleep(1)
        capture(app, "70-block")
        app.buttons["Speed test"].click()
        XCTAssertTrue(app.buttons["start-speed"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "71-speed-start")
        shrink(app)
        capture(app, "82-speed-small")
        app.buttons["Block"].firstMatch.click()
        sleep(1)
        capture(app, "83-block-small")

        // Taking everything out leaves the file as it was.
        app.buttons["Unblock example.com"].click()
        XCTAssertTrue(app.buttons["Unblock example.com"].waitForNonExistence(timeout: 10))
        app.buttons["Unblock youtube.com"].click()
        XCTAssertTrue(app.buttons["Unblock youtube.com"].waitForNonExistence(timeout: 10))
        app.buttons["Unblock 203.0.113.0/24"].click()
        XCTAssertTrue(app.buttons["Unblock 203.0.113.0/24"].waitForNonExistence(timeout: 10))
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), "127.0.0.1 localhost\n")
        app.terminate()
    }

    /// The settings of macOS did not let everything go the last time.
    func testWhatStayedIsToldAndTakenOut() throws {
        let home = try temporaryHome()
        try "127.0.0.1 localhost\n".write(to: home.appendingPathComponent("hosts"), atomically: true, encoding: .utf8)
        let folder = home.appendingPathComponent("org.brisa.blocker")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let list = folder.appendingPathComponent("list")
        try "# What Brisa blocks.\n".write(to: list, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: list.path)
        let app = launch(home)
        app.buttons["nav-network"].click()
        app.buttons["Block"].firstMatch.click()
        XCTAssertTrue(app.buttons["Try now"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Nothing is blocked"].exists, "A site may still be")
        sleep(1)
        shrink(app)
        capture(app, "70-block-unfinished-small")
        app.buttons["Try now"].click()
        XCTAssertTrue(app.buttons["Try now"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Nothing is blocked"].waitForExistence(timeout: 5))
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        app.terminate()
    }

    /// The states a test machine does not reach by itself, with invented facts that say so.
    func testWhatIsStillOpenIsToldWithWhatToDo() throws {
        let home = try temporaryHome()
        try "127.0.0.1 localhost\n".write(to: home.appendingPathComponent("hosts"), atomically: true, encoding: .utf8)
        let app = launch(home)
        app.buttons["nav-network"].click()
        app.buttons["Block"].firstMatch.click()
        XCTAssertTrue(app.buttons["block-add"].waitForExistence(timeout: 5))
        sleep(1)
        type("youtube.com, example.com", in: app)
        XCTAssertTrue(truth(app, "Nothing gets through"))
        func invent(_ text: String) throws {
            try text.write(to: home.appendingPathComponent("block-facts.json"), atomically: true, encoding: .utf8)
            app.buttons["Check again"].click()
        }
        let both = #"["youtube.com", "example.com"]"#
        func facts(named: String, automatic: String = "ours", open: String = "[]") -> String {
            #"{"reached": [], "named": \#(named), "routed": \#(both), "covered": \#(both), "automatic": "\#(automatic)", "loaded": true, "kept": true, "open": \#(open), "old": false}"#
        }
        try invent(facts(named: both, open: #"[{"id": "org.example.none", "name": "Safari"}]"#))
        XCTAssertTrue(truth(app, "Reopen Safari to finish"))
        XCTAssertTrue(testData(app).exists)
        XCTAssertTrue(app.buttons["block-action"].exists)
        sleep(1)
        capture(app, "70-block-reopen")
        try invent(facts(named: #"["example.com"]"#))
        XCTAssertTrue(truth(app, "youtube.com is still open"))
        sleep(1)
        capture(app, "70-block-open")
        try invent(facts(named: both, automatic: "other"))
        XCTAssertTrue(truth(app, "Not blocked in every browser"))
        shrink(app)
        capture(app, "70-block-proxy-small")
        app.terminate()
    }
}
