import XCTest

@MainActor
final class NavigationTests: FlowCase {
    func testNavigationWithoutReadingPersonalFolders() {
        let app = XCUIApplication()
        // The question about permissions opens by itself only the first time.
        app.launchArguments = ["-permissionsSeen", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 10))
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["go-storage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["confirm-trash"].exists)
        app.buttons["nav-network"].click()
        XCTAssertTrue(app.staticTexts["Network"].waitForExistence(timeout: 5))
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.staticTexts["Temperature"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["test-data"].firstMatch.exists)
        app.buttons["nav-shield"].click()
        XCTAssertTrue(app.staticTexts["Security"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["stop-malware"].exists, "Nothing is scanned by itself")
        app.buttons["nav-sparkles"].click()
        XCTAssertTrue(app.staticTexts["Ask AI"].waitForExistence(timeout: 5))
        app.buttons["nav-cpu"].click()
        XCTAssertTrue(app.staticTexts["Processes"].waitForExistence(timeout: 5))
        app.terminate()
    }

    /// Every tab is on screen, without scrolling, in the first window and in the smallest one.
    func testEveryTabIsOnScreen() throws {
        let app = launch(try temporaryHome())
        let names = ["square.grid.2x2", "cpu", "thermometer.medium", "heart", "internaldrive", "trash", "shield", "network", "sparkles"]
        func check(_ least: CGFloat) {
            let window = app.windows.firstMatch.frame
            var above = app.images["Brisa"].firstMatch.exists ? app.images["Brisa"].firstMatch.frame.maxY : window.minY
            for name in names {
                let tab = app.buttons["nav-" + name]
                XCTAssertTrue(tab.isHittable, name)
                XCTAssertGreaterThanOrEqual(tab.frame.minY, above - 1, "\(name) is over the one above")
                XCTAssertGreaterThanOrEqual(tab.frame.height, least, name)
                XCTAssertGreaterThanOrEqual(tab.frame.width, 90, name)
                above = tab.frame.maxY
            }
            XCTAssertLessThanOrEqual(above, app.buttons["settings"].frame.minY + 1, "Nothing is under the buttons of the end")
            XCTAssertLessThan(app.buttons["settings"].frame.maxY, window.maxY)
        }
        sleep(1)
        check(app.windows.firstMatch.frame.height > 780 ? 62 : 50)
        app.buttons["nav-heart"].hover()
        sleep(1)
        capture(app, "c0-tabs")
        // The keyboard goes from one to the next, and around the ends.
        app.typeKey(.downArrow, modifierFlags: [.command, .option])
        XCTAssertTrue(app.staticTexts["Processes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["metrics-heading"].exists)
        app.typeKey(.upArrow, modifierFlags: [.command, .option])
        app.typeKey(.upArrow, modifierFlags: [.command, .option])
        XCTAssertTrue(app.buttons["chat-slow"].waitForExistence(timeout: 5))
        for name in names.reversed() { app.buttons["nav-" + name].click() }
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 5))
        shrink(app)
        check(46)
        capture(app, "c1-tabs-small")
        // Brisa opens again with the pointer already over a tab, as after a click on it. The sizes settle at that moment.
        app.buttons["nav-trash"].click()
        app.terminate()
        let again = launch(try temporaryHome())
        XCTAssertTrue(again.staticTexts["metrics-heading"].waitForExistence(timeout: 10))
        again.buttons["nav-shield"].hover()
        sleep(1)
        again.terminate()
    }

    /// A permission that waits for Brisa to open again, and one that was given to another build, are not a refusal.
    func testPermissionsSayWhatIsMissing() throws {
        for state in ["later", "old"] {
            let app = launch(try temporaryHome(), permissions: state)
            app.buttons["settings"].click()
            XCTAssertTrue(app.buttons["review-permissions"].waitForExistence(timeout: 5))
            app.buttons["review-permissions"].click()
            XCTAssertTrue(app.buttons["permissions-done"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["reopen-disk"].exists, state == "later")
            XCTAssertEqual(app.buttons["allow-disk"].exists, state == "old")
            XCTAssertEqual(app.buttons["added-apps"].exists, state == "later")
            XCTAssertEqual(app.buttons["allow-apps"].exists, state == "old")
            XCTAssertEqual(app.buttons["allow-folders"].exists, state == "later")
            XCTAssertEqual(app.descendants(matching: .any)["permissions-note"].firstMatch.exists, state == "old")
            sleep(1)
            capture(app, "c2-permissions-" + state)
            app.terminate()
        }
    }
}
