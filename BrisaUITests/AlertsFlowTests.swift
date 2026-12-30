import XCTest

/// What the person sees of the alerts. No test machine is hot, full and offline on request, so these walks use hours made
/// up for the test, which go through the real rules, and the screen has to say so.
@MainActor
final class AlertsFlowTests: FlowCase {
    private func open(_ wish: String?) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BRISA_TEST_HOME"] = try temporaryHome().path
        app.launchEnvironment["BRISA_TEST_ALERTS"] = wish
        app.launchEnvironment["BRISA_TEST_MOTION"] = "1"
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        return app
    }

    func testAlertsInTheAppWithTestData() throws {
        let app = try open("story")
        let toast = app.buttons["alert-toast"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 15), "What just happened shows beside the bell")
        sleep(1)
        XCTAssertTrue(testData(app).exists)
        capture(app, "a0-alert-toast")
        toast.click()
        XCTAssertTrue(app.staticTexts["Processes"].waitForExistence(timeout: 5))
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))

        let bell = app.buttons["alerts"].firstMatch
        XCTAssertEqual(bell.value as? String, "3 unread", "One was read by going there, and one was already over")
        bell.click()
        XCTAssertTrue(app.staticTexts["alerts-title"].waitForExistence(timeout: 5))
        sleep(1)
        screen("a1-alert-list")
        XCTAssertTrue(app.descendants(matching: .any)["test-data"].firstMatch.exists)
        // A click goes to the place where it is solved, and the list goes away.
        app.scrollViews.containing(.button, identifier: "alert-space").firstMatch.scroll(byDeltaX: 0, deltaY: -300)
        app.buttons["alert-space"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Cleanup"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["alerts-title"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(bell.value as? String, "2 unread")
        bell.click()
        app.buttons["alerts-read"].click()
        XCTAssertTrue(app.buttons["alerts-clear"].waitForExistence(timeout: 5), "The open list stays where VoiceOver finds it")
        app.buttons["alerts-clear"].click()
        XCTAssertTrue(app.staticTexts["All quiet"].waitForExistence(timeout: 5))
        sleep(1)
        screen("a2-alert-empty")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["alerts-title"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(bell.value as? String ?? "", "")
        app.terminate()
    }

    func testAlertSettings() throws {
        let app = try open(nil)
        XCTAssertFalse(app.buttons["alert-toast"].exists)
        app.buttons["settings"].click()
        XCTAssertTrue(app.descendants(matching: .any)["alerts-on"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        screen("a3-alert-settings")
        app.buttons["alerts-choose"].click()
        XCTAssertTrue(app.descendants(matching: .any)["alerts-connection"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["alerts-page"].firstMatch.exists)
        sleep(1)
        screen("a4-alert-groups")
        app.descendants(matching: .any)["alerts-connection"].firstMatch.click()
        XCTAssertTrue(app.descendants(matching: .any)["alerts-page"].firstMatch.waitForNonExistence(timeout: 5))
        app.descendants(matching: .any)["alerts-on"].firstMatch.click()
        XCTAssertTrue(app.buttons["alerts-choose"].waitForNonExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["alerts"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Alerts are off"].waitForExistence(timeout: 5))
        sleep(1)
        screen("a5-alerts-off")
        app.terminate()
    }

    func testAlertsInTheMenuBarWithTestData() throws {
        let app = try open("story")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.buttons["alerts"].firstMatch.waitForNonExistence(timeout: 5))
        sleep(6)
        let item = app.menuBars.statusItems.firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        cut(CGRect(x: item.frame.minX - 120, y: 0, width: 240, height: 30), "a6-menu-bar-dot")
        item.click()
        let title = app.descendants(matching: .any)["menu-panel"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        sleep(3)
        panel(title, app.buttons["open-brisa"], "a7-menu-panel-alert")
        app.buttons["panel-alerts"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["alerts-title"].waitForExistence(timeout: 5))
        sleep(1)
        panel(title, app.buttons["open-brisa"], "a8-menu-panel-list")
        // The window was closed. The click brings it back in the right place.
        app.buttons["alert-memory"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Processes"].waitForExistence(timeout: 10))
        app.terminate()
    }

    /// The real way: the question of macOS, a real notification and a click on it, with the window closed.
    func testNotificationsOfMacOS() throws {
        let app = try open("story macos")
        app.buttons["settings"].click()
        app.buttons["review-permissions"].click()
        XCTAssertTrue(app.buttons["permissions-done"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "b0-permissions")
        let center = XCUIApplication(bundleIdentifier: "com.apple.notificationcenterui")
        let allow = app.buttons["allow-notifications"].firstMatch
        if allow.exists {
            allow.click()
            sleep(3)
            screen("b1-question")
            let words = NSPredicate(format: "label CONTAINS[c] 'Notifications' OR title CONTAINS[c] 'Notifications' OR value CONTAINS[c] 'Notifications'")
            let banner = center.descendants(matching: .any).matching(words).firstMatch
            guard banner.waitForExistence(timeout: 5) else { throw XCTSkip("This machine shows no notifications") }
            banner.hover()
            sleep(1)
            screen("b2-question-hover")
            let options = center.descendants(matching: .any).matching(NSPredicate(format: "label == 'Options' OR title == 'Options'")).firstMatch
            if options.exists {
                options.click()
                sleep(1)
                screen("b3-question-options")
            }
            let yes = center.descendants(matching: .any).matching(NSPredicate(format: "label == 'Allow' OR title == 'Allow'")).firstMatch
            if yes.exists { yes.click() }
            sleep(2)
            capture(app, "b4-answered")
            XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "The row says that it is allowed")
        }
        app.terminate()
        let again = try open("story macos")
        // A pointer over an older notification keeps the next one waiting.
        again.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        again.typeKey("w", modifierFlags: .command)
        let title = NSPredicate(format: "label CONTAINS 'memory is almost' OR title CONTAINS 'memory is almost' OR value CONTAINS 'memory is almost'")
        let news = center.descendants(matching: .any).matching(title).firstMatch
        if !news.waitForExistence(timeout: 30) {
            // While the screen is shared or recorded, as in a test, macOS keeps the banner and only its list has it.
            let clock = XCUIApplication(bundleIdentifier: "com.apple.controlcenter").statusItems["com.apple.menuextra.clock"]
            if clock.exists { clock.click() }
            sleep(2)
            screen("b5-notification-center")
        }
        XCTAssertTrue(news.waitForExistence(timeout: 5), center.debugDescription)
        sleep(1)
        screen("b5-notification")
        news.click()
        let place = again.staticTexts["Processes"].waitForExistence(timeout: 10)
        screen("b6-after-click")
        XCTAssertTrue(place, "The click opens the right place, with the window closed")
        again.terminate()
    }
}
