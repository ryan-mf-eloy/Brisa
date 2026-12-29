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
        for (tier, count) in [("recommended", 8), ("check", 3), ("high", 2), ("protected", 4)] {
            XCTAssertTrue(app.buttons["tier-" + tier].label.contains(", \(count) items"), tier)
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
    private func launch(_ home: URL, sensors: String? = nil, motion: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BRISA_TEST_HOME"] = home.path
        app.launchEnvironment["BRISA_TEST_SENSORS"] = sensors
        app.launchEnvironment["BRISA_TEST_MOTION"] = motion ? "1" : nil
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
        let whole = XCUIScreen.main.screenshot().image
        guard let picture = whole.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let scale = CGFloat(picture.width) / whole.size.width
        let top = first.frame.midY - 30
        let area = CGRect(x: first.frame.minX - 48, y: top, width: 330, height: last.frame.maxY + 16 - top)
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
            "com.apple.example": [15],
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
