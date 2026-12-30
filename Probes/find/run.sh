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
        app.typeText("safari"); sleep(3); capture(app, "r1-safari")
        app.buttons["Clear search"].click(); app.typeText("chrome"); sleep(5); capture(app, "r2-chrome")
        app.buttons["Clear search"].click(); sleep(1)
        app.buttons["Every app, With what it leaves"].click(); sleep(8); capture(app, "r3-apps")
        app.buttons["kind-images"].click(); sleep(6); capture(app, "r3-images")
        app.buttons["kind-all"].click(); sleep(1)
        app.buttons["Over 1 GB, Wherever it is"].click(); sleep(8); capture(app, "r4-large"); sleep(15); capture(app, "r4-large-later")
        app.terminate()
    }
}
S
sw_vers; mdutil -s /
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests/FindTests BrisaTests/ServiceTests BrisaTests/MacIntegrationTests BrisaTests/LibraryFlowTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer BrisaUITests/CleanupFlowTests/testMissingFoldersShowAnError BrisaUITests/CleanupFlowTests/testAnalysisCanBeFollowedAndCancelled BrisaUITests/CleanupFlowTests/testMenuBarPanelWithoutTheWindow BrisaUITests/NavigationTests
grep -E "^Form|Index |First results|Learned|Apps outside|Without the index" out/tests.log | cut -c1-200
sudo mdutil -i off / > /dev/null 2>&1; tests BrisaTests/FindTests/testWithoutTheIndexTheFoldersAnswer; grep "Without the index" out/tests.log
