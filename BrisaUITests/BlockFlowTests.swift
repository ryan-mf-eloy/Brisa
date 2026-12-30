import XCTest

@MainActor
final class BlockFlowTests: FlowCase {
    /// Blocking on copies of the files of the system.
    func testBlockingAListWithOnePassword() throws {
        let home = try temporaryHome()
        try "127.0.0.1 localhost\n".write(to: home.appendingPathComponent("hosts"), atomically: true, encoding: .utf8)
        let app = launch(home)
        app.buttons["nav-network"].click()
        app.buttons["Block"].click()
        XCTAssertTrue(app.buttons["block-add"].waitForExistence(timeout: 5))
        for entry in ["https://www.example.com/page", "203.0.113.0/24", "127.0.0.1"] {
            app.textFields["block-field"].click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText(entry + "\r")
        }
        let window = app.windows.firstMatch
        XCTAssertTrue(window.descendants(matching: .any)["block-problem"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "70-block")
        app.buttons["block-apply"].click()
        XCTAssertTrue(app.buttons["block-apply"].waitForNonExistence(timeout: 10))
        let hosts = try String(contentsOf: home.appendingPathComponent("hosts"), encoding: .utf8)
        XCTAssertTrue(hosts.contains("0.0.0.0 www.example.com"))
        XCTAssertTrue(hosts.hasPrefix("127.0.0.1 localhost\n"))
        app.buttons["Speed test"].click()
        XCTAssertTrue(app.buttons["start-speed"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "71-speed-start")
        shrink(app)
        capture(app, "82-speed-small")
        app.buttons["Block"].click()
        sleep(1)
        capture(app, "83-block-small")
        app.terminate()
    }
}
