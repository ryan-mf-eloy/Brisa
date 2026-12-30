import XCTest

/// Search by name in Cleanup, as a person uses it, on files made for the test.
@MainActor
final class FindFlowTests: FlowCase {
    private func furnish(_ home: URL) throws {
        try seed(home)
        func write(_ path: String, _ kilobytes: Int, days: Double = 5) throws {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: kilobytes * 1000).write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86400)], ofItemAtPath: url.path)
        }
        for name in ["Editor", "Photo Editor"] {
            let id = "org.example." + name.lowercased().replacingOccurrences(of: " ", with: "")
            try write("Applications/\(name).app/Contents/Resources/data", 14_000)
            let info: NSDictionary = [
                "CFBundleIdentifier": id, "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleExecutable": name,
            ]
            XCTAssertTrue(info.write(to: home.appendingPathComponent("Applications/\(name).app/Contents/Info.plist"), atomically: true))
        }
        try write("Library/Caches/org.example.editor/data", 6200)
        try write("Library/Application Support/Editor/projects.db", 3100)
        try write("Library/Preferences/org.example.editor.plist", 9)
        try write("Library/Saved Application State/org.example.editor.savedState/window", 40)
        try write("Library/Keychains/editor.keychain-db", 60)
        try write("Documents/Editor projects/Poster.psd", 9000, days: 60)
        try write("Documents/Editor projects/Cover.png", 2400, days: 30)
        try write("Documents/Notes for the editor.pdf", 700, days: 12)
        try write("Movies/Editor tutorial.mov", 28_000, days: 500)
        try write("Pictures/Editor window.png", 1200, days: 3)
        try write(".config/editor/settings.json", 4)
    }

    private func found(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.buttons["found-" + name] }
    private func summary(_ app: XCUIApplication) -> String {
        let text = app.staticTexts["selection-summary"]
        return (text.value as? String) ?? text.label
    }

    /// Before any scan: the lesson, the results, a choice, the review and the way back.
    func testFindWithoutAScan() throws {
        let home = try temporaryHome()
        try furnish(home)
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: home.path + "/" + path) }
        let app = launch(home)
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["find-cleanup"].waitForExistence(timeout: 10), "The screen begins with the scan, not with a search")
        sleep(1)
        capture(app, "90-cleanup-start")
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Find anything on this Mac"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "91-search-lesson")
        app.typeText("editor")
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 15))
        sleep(2)
        capture(app, "92-search-results")
        XCTAssertTrue(found(app, "Editor projects").exists)
        XCTAssertFalse(app.buttons["review-selection"].isEnabled, "Nothing comes chosen")

        // Down goes from the field to the list. Space chooses.
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(app.checkBoxes["Select Photo Editor.app"].waitForExistence(timeout: 5))
        for _ in 0..<20 where !summary(app).hasPrefix("1 ") { usleep(250_000) }
        XCTAssertTrue(summary(app).hasPrefix("1 selected"), summary(app))
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Nothing selected"].waitForExistence(timeout: 5))

        // A folder is read before it is chosen, and what is inside goes with it.
        app.checkBoxes["Select Editor projects"].click()
        for _ in 0..<20 where !summary(app).hasPrefix("1 ") { usleep(250_000) }
        sleep(1)
        capture(app, "93-search-chosen")

        // Kinds and sizes. What was chosen stays chosen while the list changes.
        app.buttons["kind-documents"].click()
        XCTAssertTrue(found(app, "Notes for the editor.pdf").waitForExistence(timeout: 10))
        XCTAssertTrue(found(app, "Editor projects").waitForNonExistence(timeout: 5))
        app.checkBoxes["Select Notes for the editor.pdf"].click()
        XCTAssertTrue(summary(app).hasPrefix("2 selected"), summary(app))
        app.buttons["kind-video"].click()
        XCTAssertTrue(found(app, "Editor tutorial.mov").waitForExistence(timeout: 10))
        XCTAssertFalse(found(app, "Notes for the editor.pdf").exists)
        sleep(1)
        capture(app, "94-search-video")
        app.buttons["kind-all"].click()
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 10))
        app.menuButtons["Size"].firstMatch.click()
        sleep(1)
        screen("94-search-size-menu")
        app.menuItems["Over 10 MB"].click()
        let size = app.menuButtons["Size"].firstMatch
        for _ in 0..<10 where (size.value as? String) != "Over 10 MB" { usleep(300_000) }
        XCTAssertEqual(size.value as? String, "Over 10 MB")
        XCTAssertTrue(found(app, "org.example.editor").waitForNonExistence(timeout: 10))
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 10), "Apps are measured before the filter decides")
        XCTAssertTrue(found(app, "Editor projects").waitForExistence(timeout: 10))
        sleep(1)
        capture(app, "94-search-large")

        // The choice stays while the words change, and the review has everything.
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "95-search-review")
        app.buttons["confirm-trash"].click()
        XCTAssertTrue(app.buttons["undo-trash"].waitForExistence(timeout: 30))
        sleep(2)
        capture(app, "95-search-moved")
        XCTAssertFalse(exists("Documents/Editor projects"))
        XCTAssertFalse(exists("Documents/Notes for the editor.pdf"))
        XCTAssertTrue(exists("Applications/Editor.app"))
        app.buttons["undo-trash"].click()
        XCTAssertTrue(app.buttons["undo-trash"].waitForNonExistence(timeout: 30))
        XCTAssertTrue(exists("Documents/Editor projects/Poster.psd"))
        app.terminate()
    }

    /// Protected items appear and say why. What an app leaves is a list apart, never chosen by itself.
    func testProtectedItemsAndWhatAnAppLeaves() throws {
        let home = try temporaryHome()
        try furnish(home)
        let app = launch(home)
        app.buttons["nav-trash"].click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("keychain")
        XCTAssertTrue(found(app, "editor.keychain-db").waitForExistence(timeout: 15))
        XCTAssertFalse(app.checkBoxes["Select editor.keychain-db"].exists)
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Part of your account' OR value CONTAINS 'Part of your account'"))
                .firstMatch.exists)
        sleep(1)
        capture(app, "96-search-protected")
        app.buttons["Clear search"].click()
        app.typeText("editor.app")
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 15))
        found(app, "Editor.app").click()
        app.buttons["find-leftovers"].click()
        XCTAssertTrue(found(app, "org.example.editor.plist").waitForExistence(timeout: 15))
        sleep(2)
        capture(app, "97-search-leftovers")
        XCTAssertTrue(app.staticTexts["Nothing selected"].exists)
        app.checkBoxes["Select org.example.editor"].click()
        for _ in 0..<20 where !summary(app).hasPrefix("1 ") { usleep(250_000) }
        app.buttons["back-to-results"].click()
        app.checkBoxes["Select Editor.app"].click()
        for _ in 0..<20 where !summary(app).hasPrefix("2 ") { usleep(250_000) }
        XCTAssertTrue(summary(app).hasPrefix("2 selected"), summary(app))
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "98-search-review-app")
        app.buttons["confirm-trash"].click()
        XCTAssertTrue(app.buttons["Back"].firstMatch.waitForExistence(timeout: 5), "Apps are confirmed apart")
        sleep(1)
        capture(app, "98-search-review-app-question")
        app.typeKey(.escape, modifierFlags: [])
        app.buttons["Cancel"].firstMatch.click()
        app.terminate()
    }

    /// A folder of the Library that does not open may have something, and the screen may not say that nothing was left.
    func testWhatDidNotOpenIsNotTakenForNothing() throws {
        let home = try temporaryHome()
        try furnish(home)
        let shut = home.appendingPathComponent("Library/Containers").path
        try fm.createDirectory(atPath: shut, withIntermediateDirectories: true)
        let app = launch(home)
        app.buttons["nav-trash"].click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText("photo editor")
        XCTAssertTrue(found(app, "Photo Editor.app").waitForExistence(timeout: 15))
        app.buttons["find-leftovers"].click()
        XCTAssertTrue(app.staticTexts["Nothing left behind"].waitForExistence(timeout: 10), "Everything opened")
        sleep(1)
        capture(app, "97-leftovers-none")
        app.buttons["back-to-results"].click()
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: shut)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut) }
        app.buttons["find-leftovers"].click()
        XCTAssertTrue(app.buttons["open-closed"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Nothing left behind"].exists)
        sleep(1)
        capture(app, "97-leftovers-closed")
        app.buttons["back-to-results"].click()
        app.buttons["Clear search"].click()
        app.typeText("editor.app")
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 15))
        found(app, "Editor.app").click()
        app.buttons["find-leftovers"].click()
        XCTAssertTrue(found(app, "org.example.editor.plist").waitForExistence(timeout: 15))
        sleep(2)
        capture(app, "97-leftovers-some-closed")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: shut)
        app.terminate()
    }

    /// After a scan the same field looks in the whole Mac, and both choices go together.
    func testFindAfterAScanAndInTheSmallestWindow() throws {
        let home = try temporaryHome()
        try furnish(home)
        let app = launch(home)
        app.buttons["nav-trash"].click()
        XCTAssertTrue(app.buttons["find-cleanup"].waitForExistence(timeout: 10))
        app.buttons["find-cleanup"].click()
        XCTAssertTrue(app.buttons["select-recommended"].waitForExistence(timeout: 30))
        sleep(1)
        capture(app, "99-cleanup-after-scan")
        app.buttons["select-recommended"].click()
        let field = app.textFields["search-field"].firstMatch
        field.click()
        field.typeText("tutorial")
        XCTAssertTrue(found(app, "Editor tutorial.mov").waitForExistence(timeout: 15), "It was not in the folders of the scan")
        app.checkBoxes["Select Editor tutorial.mov"].click()
        XCTAssertTrue(summary(app).hasPrefix("10 selected"), summary(app))
        app.buttons["review-selection"].click()
        XCTAssertTrue(app.buttons["confirm-trash"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "99-review-both")
        app.buttons["Cancel"].firstMatch.click()

        app.buttons["Clear search"].click()
        app.typeText("zzz nothing like this")
        XCTAssertTrue(app.staticTexts["Nothing found"].firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        capture(app, "99-search-nothing")
        shrink(app)
        // Escape erases the words, and then goes back to the list of the scan.
        app.typeKey("f", modifierFlags: .command)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Find anything on this Mac"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "99-lesson-small")
        app.typeText("editor")
        XCTAssertTrue(found(app, "Editor.app").waitForExistence(timeout: 15))
        sleep(2)
        capture(app, "99-search-small")
        app.buttons["end-search"].click()
        XCTAssertTrue(app.buttons["tier-recommended"].waitForExistence(timeout: 5))
        XCTAssertTrue(summary(app).hasPrefix("10 selected"), "Leaving the search keeps the choice")
        sleep(1)
        capture(app, "99-cleanup-small")
        app.terminate()
    }
}
