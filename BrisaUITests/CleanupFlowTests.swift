import XCTest

/// Walks through the screens and keeps a picture of each state. The app runs on a disposable home folder created
/// here, passed through `BRISA_TEST_HOME`, which only Debug builds accept. Personal folders are never analyzed.
@MainActor
final class CleanupFlowTests: XCTestCase {
    private let fm = FileManager.default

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

    /// The harmless file that every scanner recognizes, inside an app made for the test.
    func testMalwareScanFindsTheTestFile() throws {
        let home = try temporaryHome()
        try seed(home)
        let app = home.appendingPathComponent("Downloads/Strange.app/Contents/MacOS")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        // In two parts, so that this source is not taken for the file.
        let sample = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-", "STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"].joined()
        try Data(sample.utf8).write(to: app.appendingPathComponent("Strange"))
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        let agent = ["Label": "org.example.updater", "ProgramArguments": ["/usr/bin/true"]] as [String: Any]
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
            .write(to: agents.appendingPathComponent("org.example.updater.plist"))
        let brisa = launch(home)
        brisa.buttons["nav-shield"].click()
        XCTAssertTrue(brisa.buttons["scan-malware-quick"].waitForExistence(timeout: 5))
        sleep(2)
        capture(brisa, "60-security")
        brisa.buttons["scan-malware-quick"].click()
        XCTAssertTrue(brisa.buttons["security-done"].waitForExistence(timeout: 60))
        sleep(2)
        capture(brisa, "61-security-found")
        let title = brisa.staticTexts["security-title"]
        XCTAssertEqual((title.value as? String) ?? title.label, "1 threat found")
        brisa.buttons["Move EICAR test file to Trash"].click()
        XCTAssertTrue(brisa.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5))
        capture(brisa, "62-security-trash")
        brisa.typeKey(.escape, modifierFlags: [])
        sleep(1)
        XCTAssertTrue(fm.fileExists(atPath: app.path + "/Strange"))
        brisa.buttons["security-done"].click()
        sleep(1)
        brisa.terminate()
    }

    /// Blocking on copies of the files of the system, one click for an assistant, and a chat with a written answer.
    func testBlockConnectAndChat() throws {
        let home = try temporaryHome()
        try "127.0.0.1 localhost\n".write(to: home.appendingPathComponent("hosts"), atomically: true, encoding: .utf8)
        let settings = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let app = launch(home, chat: true)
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
        app.buttons["nav-network"].click()
        sleep(1)
        capture(app, "82-speed-small")
        app.buttons["Block"].click()
        sleep(1)
        capture(app, "83-block-small")
        app.buttons["nav-shield"].click()
        XCTAssertTrue(app.buttons["scan-malware-quick"].waitForExistence(timeout: 10))
        sleep(3)
        capture(app, "84-security-small")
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
        settings.menuBars.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(name).click()
        settings.typeKey("a", modifierFlags: .command)
        settings.typeText(String(words[0]) + "\t" + String(words[1]) + "\r")
        let reopen = settings.buttons["Quit & Reopen"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 15), "The app is in the list with its switch on")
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
        // The sheet opens by itself when the app was added in the time before.
        if !app.buttons["permissions-done"].waitForExistence(timeout: 3) {
            app.buttons["settings"].click()
            XCTAssertTrue(app.buttons["review-permissions"].waitForExistence(timeout: 10))
            app.buttons["review-permissions"].click()
        }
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

    // MARK: Helpers

    /// An empty folder of our own, removed when the test ends.
    private func temporaryHome() throws -> URL {
        continueAfterFailure = false
        guard let real = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        let home = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Brisa-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    /// With motion, as most people use it. One test keeps the setting of the machine.
    private func launch(
        _ home: URL, sensors: String? = nil, motion: Bool = true, chat: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BRISA_TEST_HOME"] = home.path
        app.launchEnvironment["BRISA_TEST_SENSORS"] = sensors
        app.launchEnvironment["BRISA_TEST_MOTION"] = motion ? "1" : nil
        app.launchEnvironment["BRISA_TEST_CHAT"] = chat ? "1" : nil
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        return app
    }

    /// The label that marks invented values, whatever the kind of element macOS gives it.
    private func testData(_ app: XCUIApplication) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any)["test-data"].firstMatch
    }

    private func shrink(_ app: XCUIApplication) {
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -1, dy: -1))
        corner.press(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -500)))
        sleep(1)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The whole screen, for what is outside the window.
    private func screen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Only the panel, found by its first and last lines.
    private func panel(_ first: XCUIElement, _ last: XCUIElement, _ name: String) {
        let top = first.frame.midY - 30
        cut(CGRect(x: first.frame.minX - 48, y: top, width: 330, height: last.frame.maxY + 16 - top), name)
    }

    /// One part of the screen.
    private func cut(_ part: CGRect, _ name: String) {
        let whole = XCUIScreen.main.screenshot().image
        guard let picture = whole.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let scale = CGFloat(picture.width) / whole.size.width
        let area = part.intersection(CGRect(origin: .zero, size: whole.size))
        guard let cut = picture.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return }
        let shot = XCTAttachment(image: NSImage(cgImage: cut, size: area.size))
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A few pictures in a row, to see the movement.
    private func burst(_ app: XCUIApplication, _ name: String, count: Int = 5) {
        for index in 0..<count { capture(app, "\(name)-\(index)") }
    }

    private func seed(_ home: URL) throws {
        func write(_ path: String, _ megabytes: Int, days: Double = 5) throws {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: megabytes * 1_000_000).write(to: url)
            try fm.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -days * 86400)], ofItemAtPath: url.path)
        }
        // The second one belongs to an app that the test machines have, to see its name and icon.
        let caches = [
            "org.example.browser": [48, 21, 9, 4], "org.mozilla.firefox": [30, 12], "com.example.editor.app": [6, 3],
            "com.apple.example": [15], "org.brisa.example": [2],
        ]
        for (origin, sizes) in caches {
            for (i, size) in sizes.enumerated() { try write("Library/Caches/\(origin)/data-\(i)", size) }
        }
        try write("Downloads/Editor 1.dmg", 64, days: 40)
        try write("Downloads/Editor 2.pkg", 25, days: 320)
        try write("Downloads/Meeting recording.mov", 90, days: 400)
        try write("Downloads/Annual report.pdf", 3, days: 700)
        try write("Downloads/Certificate.p12", 1, days: 900)
        try write("Downloads/Project/Sources/data.csv", 8, days: 500)
        for folder in ["Downloads/Project/.git", "Downloads/Empty folder"] {
            try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }
}
