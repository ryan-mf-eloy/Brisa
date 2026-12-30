import XCTest

@MainActor
final class HealthFlowTests: FlowCase {
    private func open(_ app: XCUIApplication) {
        app.buttons["nav-heart"].click()
        XCTAssertTrue(app.staticTexts["Health"].waitForExistence(timeout: 5))
    }
    private func any(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any)[name].firstMatch
    }

    /// Whatever this machine has. The virtual ones have no battery, and their disks report nothing.
    func testTheRealMachine() throws {
        let app = launch(try temporaryHome())
        open(app)
        let nothing = any(app, "no-battery")
        let capacity = any(app, "battery-capacity")
        XCTAssertTrue(nothing.waitForExistence(timeout: 30) || capacity.exists)
        XCTAssertTrue(any(app, "drive-disk0").waitForExistence(timeout: 5))
        XCTAssertFalse(testData(app).exists)
        sleep(1)
        capture(app, "90-health-this-mac")
        shrink(app)
        capture(app, "91-health-this-mac-small")
        app.terminate()
    }

    /// Everything that can go wrong at the same time, with invented values.
    func testAWornBatteryAndSeveralDisks() throws {
        let app = launch(try temporaryHome(), health: "worn")
        XCTAssertTrue(any(app, "overview-health").waitForExistence(timeout: 10))
        sleep(1)
        capture(app, "92-overview-worn")
        any(app, "overview-health").click()
        XCTAssertTrue(any(app, "battery-advice").waitForExistence(timeout: 10))
        XCTAssertTrue(testData(app).exists)
        XCTAssertEqual(any(app, "battery-condition").value as? String ?? any(app, "battery-condition").label, "Service recommended")
        sleep(2)
        capture(app, "93-health-worn")
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -2000)
        sleep(1)
        capture(app, "94-health-worn-disks")
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 2000)
        shrink(app)
        capture(app, "95-health-worn-small")
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -2000)
        sleep(1)
        capture(app, "96-health-worn-small-disks")
        app.terminate()
    }

    /// A Mac mini or an iMac whose disk answers.
    func testADesktopWithOneDisk() throws {
        let app = launch(try temporaryHome(), health: "desktop")
        XCTAssertTrue(any(app, "overview-health").waitForExistence(timeout: 10))
        open(app)
        XCTAssertTrue(any(app, "no-battery").waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "capacity-history").exists)
        sleep(1)
        capture(app, "89-health-desktop")
        app.terminate()
    }

    /// The first day: there is no past to show yet, and the page fits in the smallest window.
    func testTheFirstDayOfALaptop() throws {
        let app = launch(try temporaryHome(), health: "fresh")
        open(app)
        XCTAssertTrue(any(app, "battery-capacity").waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "capacity-history").exists)
        sleep(1)
        capture(app, "87-health-first-day")
        shrink(app)
        capture(app, "88-health-first-day-small")
        XCTAssertTrue(app.buttons["Power cuts"].firstMatch.isHittable)
        app.terminate()
    }

    /// The most common case: a laptop that is well. The overview goes on fitting without scrolling.
    func testALaptopThatIsWell() throws {
        let app = launch(try temporaryHome(), health: "good")
        XCTAssertTrue(any(app, "overview-health").waitForExistence(timeout: 10))
        open(app)
        XCTAssertTrue(any(app, "battery-capacity").waitForExistence(timeout: 10))
        XCTAssertFalse(any(app, "battery-advice").exists)
        XCTAssertTrue(any(app, "capacity-history").exists)
        sleep(2)
        capture(app, "97-health-good")
        let term = app.buttons["Power cuts"].firstMatch
        XCTAssertTrue(term.waitForExistence(timeout: 5))
        term.click()
        sleep(1)
        capture(app, "98-health-term")
        app.typeKey(.escape, modifierFlags: [])
        shrink(app)
        capture(app, "99-health-good-small")
        app.buttons["nav-square.grid.2x2"].click()
        XCTAssertTrue(app.staticTexts["metrics-heading"].waitForExistence(timeout: 5))
        sleep(1)
        capture(app, "99-overview-health-small")
        let window = app.windows.firstMatch.frame
        let title = app.buttons["Cache details"].firstMatch
        XCTAssertTrue(title.isHittable)
        XCTAssertLessThan(title.frame.maxY, window.maxY - 120, "The tiles fit in the smallest window")
        XCTAssertTrue(window.contains(any(app, "overview-health").frame))
        app.terminate()
    }
}
