import XCTest

/// What every walk through the screens needs. The app runs on a disposable home folder created here, passed through
/// `BRISA_TEST_HOME`, which only Debug builds accept. Personal folders are never analyzed.
@MainActor
class FlowCase: XCTestCase {
    let fm = FileManager.default

    /// An empty folder of our own, removed when the test ends.
    func temporaryHome() throws -> URL {
        continueAfterFailure = false
        guard let real = realpath(fm.temporaryDirectory.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        let home = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Brisa-" + UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    /// With motion, as most people use it. One test keeps the setting of the machine.
    func launch(
        _ home: URL, sensors: String? = nil, motion: Bool = true, chat: Bool = false, health: String? = nil,
        permissions: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["BRISA_TEST_HOME"] = home.path
        app.launchEnvironment["BRISA_TEST_SENSORS"] = sensors
        app.launchEnvironment["BRISA_TEST_MOTION"] = motion ? "1" : nil
        app.launchEnvironment["BRISA_TEST_CHAT"] = chat ? "1" : nil
        app.launchEnvironment["BRISA_TEST_HEALTH"] = health
        app.launchEnvironment["BRISA_TEST_PERMISSIONS"] = permissions
        // A guide that another test left in the middle does not open its sheet here.
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-permissionsReturning", "NO"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
        return app
    }

    /// The label that marks invented values, whatever the kind of element macOS gives it.
    func testData(_ app: XCUIApplication) -> XCUIElement {
        app.windows.firstMatch.descendants(matching: .any)["test-data"].firstMatch
    }

    func shrink(_ app: XCUIApplication) {
        let corner = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -1, dy: -1))
        corner.press(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -600, dy: -500)))
        sleep(1)
    }

    func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The whole screen, for what is outside the window.
    func screen(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Only the panel, found by its first and last lines.
    func panel(_ first: XCUIElement, _ last: XCUIElement, _ name: String) {
        let top = first.frame.midY - 30
        cut(CGRect(x: first.frame.minX - 48, y: top, width: 330, height: last.frame.maxY + 16 - top), name)
    }

    /// One part of the screen.
    func cut(_ part: CGRect, _ name: String) {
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
    func burst(_ app: XCUIApplication, _ name: String, count: Int = 5) {
        for index in 0..<count { capture(app, "\(name)-\(index)") }
    }

    func seed(_ home: URL) throws {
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
