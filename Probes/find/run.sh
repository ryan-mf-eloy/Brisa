cat >> BrisaUITests/FindFlowTests.swift <<'S'
extension FindFlowTests {
    func testProbeTheRealMac() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-permissionsSeen", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        app.buttons["nav-trash"].click()
        app.typeKey("f", modifierFlags: .command)
        sleep(1)
        app.typeText("safari"); sleep(4); capture(app, "r1-safari")
        app.buttons["Clear search"].click(); app.typeText("chrome"); sleep(5); capture(app, "r2-chrome")
        if app.buttons["find-leftovers"].exists { app.buttons["find-leftovers"].click(); sleep(5); capture(app, "r2-chrome-leaves"); app.buttons["back-to-results"].click() }
        app.buttons["Clear search"].click(); sleep(1)
        app.buttons["Every app, With what it leaves"].click(); sleep(8); capture(app, "r3-apps")
        app.buttons["kind-all"].click(); sleep(1)
        app.buttons["Over 1 GB, Wherever it is"].click(); sleep(12); capture(app, "r4-large")
        app.terminate()
    }
}
S
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests/FindTests BrisaUITests/FindFlowTests
grep -E "Index |First results|Learned|Apps outside|Without the index" out/tests.log | cut -c1-200
sudo mdutil -i off / > /dev/null 2>&1; tests BrisaTests/FindTests/testWithoutTheIndexTheFoldersAnswer; grep "Without the index" out/tests.log
