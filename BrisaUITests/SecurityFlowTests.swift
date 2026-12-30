import XCTest

@MainActor
final class SecurityFlowTests: FlowCase {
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
        shrink(brisa)
        capture(brisa, "84-security-small")
        brisa.terminate()
    }
}
