import XCTest

@MainActor
final class SecurityFlowTests: FlowCase {
    // In parts, so that this source is not taken for what it writes. None of these files is ever run.
    private static let eicar = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-", "STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"].joined()
    private static let thief = [
        "#!/bin/bash\nexit 0\nPASS=$(osa", "script -e 'dis", "play dialog \"System\" default answer \"\" with hid", "den answer')\n",
        "ds", "cl . auth", "only \"$USER\" \"$PASS\"\ncp ~/Library/Keychains/lo", "gin.keychain", "-db /tmp/x\n",
    ].joined()

    /// An app with the harmless file that every scanner recognizes, and items that open alone, one of each level.
    private func furnish(_ home: URL, threats: Bool) throws {
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        func agent(_ label: String, _ words: [String]) throws {
            try PropertyListSerialization.data(fromPropertyList: ["Label": label, "ProgramArguments": words] as [String: Any], format: .xml, options: 0)
                .write(to: agents.appendingPathComponent(label + ".plist"))
        }
        try agent("org.example.updater", ["/usr/bin/true"])
        guard threats else { return }
        let hidden = home.appendingPathComponent("Library/.cache-data")
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data(Self.thief.utf8).write(to: hidden.appendingPathComponent("update"))
        try agent("com.apple.update.helper", ["/bin/bash", hidden.path + "/update"])
        try agent("org.example.sync", ["/bin/sh", home.path + "/Library/.sync/run.sh"])
        try fm.createDirectory(at: home.appendingPathComponent("Library/.sync"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: home.appendingPathComponent("Library/.sync/run.sh"))
        try agent("com.example.old-printer", ["/Applications/Old Printer.app/Contents/MacOS/Helper"])
        try Data("127.0.0.1 localhost\n203.0.113.7 www.paypal.com\n".utf8).write(to: home.appendingPathComponent("hosts"))
    }

    private func pane(_ brisa: XCUIApplication, _ name: String) {
        let button = brisa.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), name)
        button.click()
        sleep(1)
    }
    private func text(_ element: XCUIElement) -> String { (element.value as? String) ?? element.label }

    /// A scan, the quarantine, the way back, the history and the smallest window.
    func testMalwareScanFindsTheTestFile() throws {
        let home = try temporaryHome()
        try seed(home)
        try furnish(home, threats: false)
        let app = home.appendingPathComponent("Downloads/Strange.app/Contents/MacOS")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try Data(Self.eicar.utf8).write(to: app.appendingPathComponent("Strange"))
        let brisa = launch(home)
        brisa.buttons["nav-shield"].click()
        XCTAssertTrue(brisa.buttons["scan-malware-quick"].waitForExistence(timeout: 5))
        sleep(3)
        XCTAssertEqual(text(brisa.staticTexts["live-state"]), "On")
        capture(brisa, "60-security")
        brisa.buttons["scan-malware-quick"].click()
        XCTAssertTrue(brisa.buttons["security-done"].waitForExistence(timeout: 60))
        sleep(2)
        capture(brisa, "61-security-found")
        XCTAssertEqual(text(brisa.staticTexts["security-title"]), "1 threat found")
        // The threat is already open. The Trash asks first, and Cancel changes nothing.
        brisa.buttons["Move EICAR test file to Trash"].click()
        XCTAssertTrue(brisa.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5))
        capture(brisa, "62-security-trash")
        brisa.typeKey(.escape, modifierFlags: [])
        sleep(1)
        XCTAssertTrue(fm.fileExists(atPath: app.path + "/Strange"))
        // To the quarantine and back, and there again.
        brisa.buttons["Put EICAR test file in quarantine"].click()
        XCTAssertTrue(brisa.buttons["security-undo"].waitForExistence(timeout: 10))
        XCTAssertFalse(fm.fileExists(atPath: app.path + "/Strange"))
        XCTAssertEqual(text(brisa.staticTexts["security-title"]), "Taken care of")
        brisa.buttons["security-closed"].click()
        sleep(1)
        capture(brisa, "63-security-quarantined")
        brisa.buttons["security-undo"].click()
        let back = NSPredicate { _, _ in FileManager.default.fileExists(atPath: app.path + "/Strange") }
        wait(for: [XCTNSPredicateExpectation(predicate: back, object: nil)], timeout: 10)
        brisa.buttons["security-done"].click()
        brisa.buttons["scan-malware-quick"].click()
        XCTAssertTrue(brisa.buttons["security-done"].waitForExistence(timeout: 60))
        brisa.buttons["Put EICAR test file in quarantine"].click()
        XCTAssertTrue(brisa.buttons["security-undo"].waitForExistence(timeout: 10))
        brisa.buttons["security-done"].click()
        pane(brisa, "Quarantine")
        XCTAssertTrue(brisa.buttons["Give Strange.app back"].exists)
        capture(brisa, "64-security-quarantine")
        pane(brisa, "History")
        XCTAssertTrue(brisa.buttons["history-clear"].exists)
        capture(brisa, "65-security-history")
        shrink(brisa)
        capture(brisa, "84-security-small-history")
        pane(brisa, "Quarantine")
        // Mine after all: it goes back, and is trusted.
        brisa.buttons["Give Strange.app back"].click()
        XCTAssertTrue(brisa.buttons["Stop trusting EICAR test file"].waitForExistence(timeout: 10))
        XCTAssertTrue(fm.fileExists(atPath: app.path + "/Strange"))
        capture(brisa, "84-security-small-quarantine")
        pane(brisa, "Protection")
        capture(brisa, "84-security-small")
        brisa.terminate()
    }

    /// Something bad arrives while the person looks at another screen.
    func testLiveProtectionShowsWhatArrived() throws {
        let home = try temporaryHome()
        try fm.createDirectory(at: home.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        let brisa = launch(home)
        sleep(3)
        try Data("nothing here".utf8).write(to: home.appendingPathComponent("Downloads/Invoice.txt"))
        let bad = home.appendingPathComponent("Downloads/Install Player.command")
        try Data(Self.thief.utf8).write(to: bad)
        brisa.buttons["nav-shield"].click()
        let waiting = brisa.descendants(matching: .any)["security-waiting"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 45))
        XCTAssertTrue(fm.fileExists(atPath: bad.path), "Nothing moves by itself")
        sleep(2)
        capture(brisa, "66-security-arrived")
        shrink(brisa)
        capture(brisa, "84-security-small-arrived")
        brisa.buttons["Trust Password stealer"].click()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 10))
        brisa.buttons["live-switch"].click()
        sleep(1)
        XCTAssertEqual(text(brisa.staticTexts["live-state"]), "Off")
        capture(brisa, "67-security-live-off")
        brisa.terminate()
    }

    /// Before the person allows Downloads and the Desktop, macOS is not asked for anything, and the screen says what is missing.
    func testFoldersWaitForThePerson() throws {
        let home = try temporaryHome()
        try fm.createDirectory(at: home.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        let brisa = XCUIApplication()
        for (name, value) in ["BRISA_TEST_HOME": home.path, "BRISA_TEST_SHUT": "1", "BRISA_TEST_MOTION": "1"] { brisa.launchEnvironment[name] = value }
        brisa.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        brisa.launch()
        XCTAssertTrue(brisa.windows.firstMatch.waitForExistence(timeout: 15))
        try Data(Self.thief.utf8).write(to: home.appendingPathComponent("Downloads/tool.sh"))
        brisa.buttons["nav-shield"].click()
        XCTAssertTrue(brisa.buttons["live-widen"].waitForExistence(timeout: 10))
        sleep(8)
        XCTAssertFalse(brisa.descendants(matching: .any)["security-waiting"].firstMatch.exists, "A folder that is not allowed is left alone")
        shrink(brisa)
        capture(brisa, "67-security-folders")
        brisa.terminate()
    }

    /// An app that is open: the screen says what will happen to it before the click. macOS does not let the interface tests open
    /// a program they made, so whoever runs them gives one: `BRISA_OPEN_APP=/folder/.x/Sync.app`, already open.
    func testAnOpenAppIsAnnounced() throws {
        guard let app = ProcessInfo.processInfo.environment["BRISA_OPEN_APP"] else { throw XCTSkip("Only with an app to ask") }
        let home = try temporaryHome()
        try furnish(home, threats: false)
        let program = app + "/Contents/MacOS/" + (try fm.contentsOfDirectory(atPath: app + "/Contents/MacOS").first ?? "applet")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "org.example.sync", "Program": program] as [String: Any], format: .xml, options: 0)
            .write(to: home.appendingPathComponent("Library/LaunchAgents/org.example.sync.plist"))
        let brisa = launch(home)
        brisa.buttons["nav-shield"].click()
        let row = brisa.buttons["case-org.example.sync"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.click()
        sleep(1)
        shrink(brisa)
        capture(brisa, "70-security-open-app")
        let warning = brisa.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Brisa asks it to quit first", "Brisa asks it to quit first")).firstMatch
        XCTAssertTrue(warning.exists)
        brisa.buttons["Put org.example.sync in quarantine"].firstMatch.click()
        XCTAssertTrue(brisa.buttons["security-undo"].waitForExistence(timeout: 30))
        XCTAssertFalse(fm.fileExists(atPath: app), "The app goes with what opens it")
        capture(brisa, "70-security-open-app-moved")
        brisa.terminate()
    }

    /// One of each level among what opens alone.
    func testAuditExplainsWhatOpensAlone() throws {
        let home = try temporaryHome()
        try furnish(home, threats: true)
        let brisa = launch(home)
        brisa.buttons["nav-shield"].click()
        pane(brisa, "Opens by itself")
        XCTAssertTrue(brisa.staticTexts["startup-title"].waitForExistence(timeout: 20))
        sleep(1)
        XCTAssertEqual(text(brisa.staticTexts["startup-title"]), "3 things to look at")
        capture(brisa, "68-security-alone")
        for name in ["Sites sent to another place", "com.example.old-printer"] {
            let row = brisa.buttons["case-" + name]
            XCTAssertTrue(row.exists, name)
            row.click()
            sleep(1)
            capture(brisa, "69-security-" + (name.hasPrefix("Sites") ? "suspicious" : "notice"))
        }
        shrink(brisa)
        capture(brisa, "84-security-small-alone")
        brisa.terminate()
    }
}
