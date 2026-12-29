import XCTest

@MainActor
final class NavigationTests: XCTestCase {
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
}
