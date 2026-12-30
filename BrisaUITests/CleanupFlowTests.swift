import XCTest

/// Walks through the screens and keeps a picture of each state.
@MainActor
final class CleanupFlowTests: FlowCase {
    func testScreensWithRealMetrics() throws {
        let home = try temporaryHome()
        let app = launch(home)
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)["Processor history"].firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        capture(app, "01-overview")
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "02-storage-start")
        // Only the description of the deep analysis. It is never started here.
        app.buttons["scan-deep"].click()
        sleep(1)
        capture(app, "02-storage-deep")
        app.buttons["scan-quick"].click()
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["find-cleanup"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-selection"].exists)
        sleep(1)
        capture(app, "03-cleanup-start")
        app.buttons["nav-network"].click()
        burst(app, "04-network-arriving", count: 3)
        sleep(9)
        XCTAssertFalse(app.staticTexts["Collecting samples"].exists, "Two readings are enough for a speed")
        // The public address is the only thing that needs a request. It is never asked by itself.
        XCTAssertTrue(app.buttons["public-address"].exists)
        capture(app, "04-network")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.staticTexts["Temperature"].waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(testData(app).exists)
        capture(app, "08-temperature-real")
        // Only machines that report sensors have the list.
        if app.buttons["Sensors"].exists {
            app.buttons["Sensors"].click()
            sleep(1)
            capture(app, "09-sensors-real")
            app.buttons["Summary"].click()
        }
        app.buttons["nav-cpu"].click()
        sleep(4)
        capture(app, "05-processes")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'xcodebuild'")).firstMatch
        if row.exists && row.isHittable {
            row.click()
            sleep(1)
            capture(app, "05-processes-detail")
        }
        shrink(app)
        app.buttons["nav-network"].click()
        sleep(5)
        capture(app, "06-network-small")
        app.buttons["nav-cpu"].click()
        sleep(3)
        capture(app, "06-processes-small")
        app.buttons["nav-square.grid.2x2"].click()
        sleep(1)
        capture(app, "07-overview-small")
        app.terminate()
    }

    /// The app goes on in the menu bar without its window, and brings it back from there.
    func testMenuBarPanelWithoutTheWindow() throws {
        let home = try temporaryHome()
        try seed(home)
        let app = launch(home)
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.buttons["nav-trash"].waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(app.state, .notRunning)
        let item = app.menuBars.statusItems.firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        let title = app.descendants(matching: .any)["menu-panel"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        sleep(5)
        screen("50-menu-panel")
        app.buttons["Find"].firstMatch.click()
        sleep(3)
        screen("51-menu-panel-found")
        panel(title, app.buttons["open-brisa"], "52-menu-panel")
        app.buttons["open-brisa"].click()
        XCTAssertTrue(app.buttons["nav-trash"].waitForExistence(timeout: 5))
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["select-recommended"].waitForExistence(timeout: 10))
        app.terminate()
    }

    /// Not every virtual machine has sensors, and none overheats on request. These pictures use values made for the
    /// test, and the screen has to say so.
    func testTemperatureWithTestData() throws {
        let home = try temporaryHome()
        var app = launch(home, sensors: "normal")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(testData(app).waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["Temperature history"].firstMatch.waitForExistence(timeout: 10))
        sleep(12)
        capture(app, "30-temperature-summary")
        app.buttons["Sensors"].click()
        XCTAssertTrue(app.buttons["copy-readings"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "31-temperature-sensors")
        // Recent chips have many sensors in one part. The rest waits for a click.
        let window = app.windows.firstMatch
        XCTAssertFalse(window.descendants(matching: .any)["sensor-Tp0j"].firstMatch.exists)
        app.buttons["Show all 12"].click()
        XCTAssertTrue(window.descendants(matching: .any)["sensor-Tp0j"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "31-temperature-sensors-all")
        app.buttons["Show less"].click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("battery")
        // By identifier: a search by value reads every element of the app, menus included, and may time out.
        XCTAssertTrue(window.descendants(matching: .any)["sensor-TB0T"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(window.descendants(matching: .any)["sensor-Tp01"].firstMatch.exists)
        capture(app, "32-temperature-search")
        app.buttons["Clear search"].click()
        app.buttons["°F"].click()
        app.buttons["Summary"].click()
        shrink(app)
        capture(app, "33-temperature-small-fahrenheit")
        app.buttons["°C"].click()
        app.terminate()

        app = launch(home, sensors: "hot")
        sleep(5)
        capture(app, "34-overview-hot")
        app.buttons["nav-thermometer.medium"].click()
        XCTAssertTrue(app.buttons["See what is running"].waitForExistence(timeout: 5))
        sleep(4)
        capture(app, "35-temperature-hot")
        app.buttons["See what is running"].click()
        XCTAssertTrue(app.staticTexts["Processes"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testReviewCleanAndUndo() throws {
        let home = try temporaryHome()
        try seed(home)
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.path + "/" + path) }
        let app = launch(home)
        // The whole search happens in Cleanup, without going through Storage.
        app.buttons["next-step"].click()
        XCTAssertTrue(app.buttons["find-cleanup"].waitForExistence(timeout: 5))
        app.buttons["find-cleanup"].click()
        XCTAssertTrue(app.buttons["select-recommended"].waitForExistence(timeout: 30))
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["review-files"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "10-explorer")
        let folder = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Caches'")).firstMatch
        if folder.exists {
            folder.click()
            burst(app, "10-explorer-opening")
            app.buttons["Up"].click()
            sleep(1)
        }
        app.buttons["nav-square.grid.2x2"].click()
        sleep(2)
        capture(app, "11-overview-scanned")
        app.buttons["next-step"].click()
        XCTAssertTrue(app.buttons["review-selection"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["review-selection"].isEnabled)
        sleep(1)
        capture(app, "12-cleanup-recommended")
        for (tier, count) in [("recommended", 8), ("check", 4), ("high", 5), ("protected", 1)] {
            let items = count == 1 ? "1 item" : "\(count) items"
            XCTAssertTrue(app.buttons["tier-" + tier].label.contains(", \(items),"), app.buttons["tier-" + tier].label)
        }
        for tier in ["check", "high", "protected"] {
            app.buttons["tier-" + tier].click()
            sleep(1)
            capture(app, "12-cleanup-" + tier)
        }
        XCTAssertFalse(app.buttons["select-all"].exists, "Protected items have nothing to select")
        app.buttons["filters"].click()
        sleep(1)
        capture(app, "12-cleanup-filters")
        app.typeKey(.escape, modifierFlags: [])

        app.buttons["tier-recommended"].click()
        let mark = app.checkBoxes["Select cache of org.example.browser"]
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertFalse(app.checkBoxes["Select cache of com.apple.example"].exists)
        let summary = app.staticTexts["selection-summary"]
        func selected(_ count: Int) -> Bool { ((summary.value as? String) ?? summary.label).hasPrefix("\(count) ") }
        app.buttons["select-recommended"].click()
        sleep(1)
        XCTAssertTrue(selected(8), "One click marks the caches and nothing else")
        capture(app, "13-cleanup-selected")
        app.buttons["clear-selection"].click()
        mark.click()
        sleep(1)
        capture(app, "13-cleanup-cache")

        // Keyboard: down to the next app, space marks and unmarks it, return opens its files.
        XCTAssertTrue(selected(4))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'org.example.browser'")).firstMatch.click()
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(selected(6))
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(selected(4))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["back"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "13-cleanup-app-files")

        app.buttons["tier-check"].click()
        XCTAssertTrue(app.buttons["select-installer"].waitForExistence(timeout: 5))
        app.buttons["select-installer"].click()
        sleep(1)
        XCTAssertTrue(selected(6))
        capture(app, "14-cleanup-installers")
        shrink(app)
        capture(app, "15-cleanup-small")

        XCTAssertTrue(app.buttons["review-selection"].isEnabled)
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        app.checkBoxes["Include Editor 2.pkg"].click()
        sleep(1)
        capture(app, "16-confirm")
        app.buttons["confirm-trash"].click()
        burst(app, "16-moving", count: 12)
        XCTAssertTrue(app.buttons["undo-trash"].waitForExistence(timeout: 30))
        sleep(2)
        capture(app, "17-result")
        // The question appears, says that it is for good, and is refused here.
        app.buttons["empty-trash"].click()
        XCTAssertTrue(app.buttons["Erase everything"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "17-empty-trash")
        // By the keyboard: the Touch Bar has a button with the same name.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.buttons["Erase everything"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(exists("Downloads/Editor 1.dmg"))
        XCTAssertTrue(exists("Downloads/Editor 2.pkg"))
        XCTAssertFalse(exists("Library/Caches/org.example.browser/data-0"))
        XCTAssertTrue(exists("Library/Caches/com.apple.example/data-0"))
        app.buttons["undo-trash"].click()
        XCTAssertTrue(app.buttons["undo-trash"].waitForNonExistence(timeout: 30))
        sleep(2)
        capture(app, "18-undone")
        XCTAssertTrue(exists("Downloads/Editor 1.dmg"))
        XCTAssertTrue(exists("Library/Caches/org.example.browser/data-0"))
        app.terminate()
    }

    /// Any item of the explorer can be chosen, and the reason is there for the ones that stay.
    func testChoosingInTheExplorer() throws {
        let home = try temporaryHome()
        try seed(home)
        let app = launch(home)
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        let downloads = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Downloads'")).firstMatch
        XCTAssertTrue(downloads.waitForExistence(timeout: 30))
        downloads.click()
        let actions = app.descendants(matching: .any)["Actions for Project"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.click()
        app.menuItems["Select for cleanup"].click()
        XCTAssertTrue(app.buttons["review-picked"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "19-explorer-picked")
        app.buttons["review-picked"].click()
        XCTAssertTrue(app.buttons["review-selection"].waitForExistence(timeout: 5))
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "19-confirm-folder")
        app.buttons["Cancel"].firstMatch.click()
        app.terminate()
    }

    /// The real System Settings of the test machine: the card stays beside its window and goes away with it.
    func testGuideStaysBesideSystemSettings() throws {
        let (app, settings, tile) = try guide()
        defer { settings.terminate() }
        let area = settings.windows.firstMatch.frame.union(tile.frame).insetBy(dx: -40, dy: -40)
        for index in 0..<8 {
            cut(area, "85-guide-\(index)")
            usleep(450_000)
        }
        XCTAssertGreaterThan(tile.frame.midX, settings.windows.firstMatch.frame.midX, "Under the list, not under the sidebar")
        spot(app.buttons["guide-close"], in: settings).click()
        XCTAssertTrue(tile.waitForNonExistence(timeout: 5))
        XCTAssertTrue(settings.windows.firstMatch.exists, "Closing the guide leaves the settings open")
    }

    /// The list of macOS takes the app that leaves the card.
    func testTheListOfMacOSTakesTheApp() throws {
        let (app, settings, tile) = try guide()
        defer { settings.terminate() }
        let origin = settings.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let frame = settings.windows.firstMatch.frame
        let list = origin.withOffset(CGVector(dx: frame.width - 250, dy: 152))
        // The window opens before its list on a slow machine.
        XCTAssertTrue(settings.buttons["Add"].firstMatch.waitForExistence(timeout: 20))
        spot(tile, in: settings).click(forDuration: 0.4, thenDragTo: list, withVelocity: 400, thenHoldForDuration: 0.6)
        sleep(3)
        screen("86-guide-dropped")
        // macOS asks for the password in a window of its own, and the card leaves it free.
        XCTAssertFalse(tile.exists)
        guard let words = ProcessInfo.processInfo.environment["BRISA_ADMIN"]?.split(separator: ":"), words.count == 2 else {
            settings.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(tile.waitForExistence(timeout: 15), "Without the password the guide starts again")
            return
        }
        // An administrator made for the test, on a machine that is thrown away.
        // The password window is not in the list of elements. Its name field stays in the middle of the settings.
        let name = CGVector(dx: frame.midX, dy: frame.minY + 346)
        let reopen = settings.buttons["Quit & Reopen"].firstMatch
        // A machine that is very busy may lose a letter, and then macOS asks again in the same window.
        for attempt in 0..<3 where !reopen.exists {
            settings.menuBars.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(name).click()
            settings.typeKey("a", modifierFlags: .command)
            settings.typeText(String(words[0]))
            settings.typeKey(.tab, modifierFlags: [])
            settings.typeText(String(words[1]))
            usleep(500_000)
            settings.typeKey(.return, modifierFlags: [])
            if !reopen.waitForExistence(timeout: 12) { screen("86-guide-password-\(attempt)") }
        }
        XCTAssertTrue(reopen.exists, "The app is in the list with its switch on")
        screen("88-guide-added")
        let old = running().first
        // The button exists in the Touch Bar too, where a test cannot press it. It is also the one of Return.
        if ProcessInfo.processInfo.environment["BRISA_LATER"] == nil {
            settings.typeKey(.return, modifierFlags: [])
        } else {
            // "Later", and then the button of the card.
            let later = settings.buttons.matching(NSPredicate(format: "title == 'Later' OR label == 'Later'"))
            let button = try XCTUnwrap(later.allElementsBoundByIndex.first { frame.contains($0.frame) })
            let place = CGVector(dx: button.frame.midX, dy: button.frame.midY)
            settings.menuBars.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(place).click()
            XCTAssertTrue(app.buttons["guide-reopen"].waitForExistence(timeout: 10))
            sleep(3)
            screen("89-guide-later")
            spot(app.buttons["guide-reopen"], in: settings).click()
        }
        // Brisa closes with its sheet open, comes back by itself and shows the sheet again.
        for _ in 0..<40 where running().isEmpty || running().contains(where: { $0 == old }) { usleep(200_000) }
        XCTAssertEqual(running().count, 1, "Never two of them")
        XCTAssertNotEqual(running().first, old, "The old one quit")
        let new = XCUIApplication(bundleIdentifier: "org.brisa.Brisa")
        XCTAssertTrue(new.wait(for: .runningForeground, timeout: 30))
        XCTAssertTrue(new.buttons["permissions-done"].waitForExistence(timeout: 15))
        sleep(2)
        screen("87-permissions-after")
        XCTAssertFalse(new.buttons["allow-apps"].exists, "The row says that it is allowed")
        XCTAssertEqual(running().count, 1)
        new.terminate()
    }

    /// The copies of Brisa that are open.
    private func running() -> [pid_t] {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        return NSRunningApplication.runningApplications(withBundleIdentifier: "org.brisa.Brisa").map(\.processIdentifier)
    }

    /// The middle of something in the card, reached through System Settings. A click on an element of Brisa would bring
    /// Brisa to the front first, and a person does not do that.
    private func spot(_ element: XCUIElement, in settings: XCUIApplication) -> XCUICoordinate {
        let window = settings.windows.firstMatch
        let offset = CGVector(dx: element.frame.midX - window.frame.minX, dy: element.frame.midY - window.frame.minY)
        return window.coordinate(withNormalizedOffset: .zero).withOffset(offset)
    }

    /// Opens App Management from the sheet of permissions.
    private func guide() throws -> (XCUIApplication, XCUIApplication, XCUIElement) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.systempreferences")
        settings.terminate()
        let app = launch(try temporaryHome())
        app.buttons["settings"].click()
        XCTAssertTrue(app.buttons["review-permissions"].waitForExistence(timeout: 10))
        app.buttons["review-permissions"].click()
        XCTAssertTrue(app.buttons["allow-apps"].waitForExistence(timeout: 5))
        app.buttons["allow-apps"].click()
        let tile = app.descendants(matching: .any)["guide-app"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 30), "The card arrives with the window of System Settings")
        return (app, settings, tile)
    }

    /// The real test of macOS, once, with the internet of the machine.
    func testInternetSpeed() throws {
        let app = launch(try temporaryHome())
        app.buttons["nav-network"].click()
        app.buttons["Speed test"].click()
        XCTAssertTrue(app.buttons["start-speed"].waitForExistence(timeout: 5))
        app.buttons["start-speed"].click()
        XCTAssertTrue(app.buttons["stop-speed"].waitForExistence(timeout: 5))
        sleep(8)
        capture(app, "77-speed-running")
        let again = app.buttons["Test again"]
        XCTAssertTrue(again.waitForExistence(timeout: 90))
        sleep(2)
        capture(app, "78-speed-result")
        app.terminate()
    }

    /// Uses many empty files of our own so that the analysis lasts long enough to be seen and cancelled.
    func testAnalysisCanBeFollowedAndCancelled() throws {
        let home = try temporaryHome()
        for group in 0..<60 {
            let folder = home.path + "/Downloads/Batch \(group)"
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for i in 0..<1000 { fm.createFile(atPath: "\(folder)/\(i)", contents: nil) }
        }
        let app = launch(home)
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        let cancel = app.buttons["cancel-scan"]
        guard cancel.waitForExistence(timeout: 2) else { throw XCTSkip("The scan ended before the picture") }
        burst(app, "22-scan-running", count: 4)
        guard cancel.exists else { throw XCTSkip("The scan ended before it was cancelled") }
        cancel.click()
        XCTAssertTrue(app.buttons["new-scan"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["review-files"].isEnabled)
        sleep(1)
        capture(app, "23-scan-cancelled")
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.staticTexts["Scan cancelled"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "24-cleanup-cancelled")
        app.terminate()
    }

    func testMissingFoldersShowAnError() throws {
        let app = launch(try temporaryHome(), motion: false)
        app.buttons["nav-internaldrive"].click()
        XCTAssertTrue(app.buttons["start-scan"].waitForExistence(timeout: 5))
        app.buttons["start-scan"].click()
        sleep(2)
        capture(app, "20-scan-failed")
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["scan-again"].waitForExistence(timeout: 5))
        capture(app, "21-cleanup-error")
        app.terminate()
    }
}
