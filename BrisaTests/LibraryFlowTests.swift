import AppKit
import BrisaCore
import Foundation
import SwiftUI
import XCTest

/// The flow behind the screens, on real macOS. Each test creates its own temporary home and Brisa only sees that.
/// Items sent to the Trash are returned by Brisa itself. Nothing in the Trash is ever deleted here.
@MainActor
final class LibraryFlowTests: XCTestCase {
    func testAnalyzeReviewCleanAndUndo() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let mark = UUID().uuidString
        try cache(f, "org.example.app", files: 3)
        try cache(f, "com.apple.example", files: 2)
        try f.file(mark + ".dmg", text: "installer")
        try f.file(mark + ".key", text: "key")
        let model = LibraryModel(home: f.home)
        let monitor = Monitor()
        XCTAssertEqual(model.defaults, [f.home + "/Library/Caches", f.folder])
        model.scan()
        try await wait { !model.busy }
        XCTAssertNil(model.errorText)
        XCTAssertTrue(model.canReview)
        XCTAssertTrue(model.selected.isEmpty, "Nothing may come selected after a scan")
        XCTAssertEqual(model.overview?.eligible, 6)
        XCTAssertNil(model.review())
        XCTAssertEqual(model.tiers[.recommended]?[.cache]?.count, 3)
        XCTAssertEqual(model.tiers[.check]?[.installer]?.count, 1)
        XCTAssertEqual(model.tiers[.check]?[.cache]?.count, 2, "Caches of Apple can go, and are not a recommendation")
        XCTAssertEqual(model.owners.map(\.origin), ["org.example.app"])
        await model.markRecommended()
        XCTAssertEqual(model.selected.count, 3, "The recommendation is only for files that apps create again")
        XCTAssertTrue(model.selected.values.allSatisfy(\.cache))
        XCTAssertEqual(model.selectedTiers, [.recommended: 3])
        model.unmarkAll()
        XCTAssertTrue(model.selectedTiers.isEmpty)

        var query = Query()
        query.category = .cache
        query.tier = .recommended
        await model.markAll(query)
        XCTAssertEqual(model.markedOrigins, ["org.example.app": 3])
        query.tier = nil
        query.category = .old
        await model.markAll(query)
        XCTAssertEqual(model.selected.count, 3, "Personal files do not accept bulk selection")
        query.category = .installer
        await model.markAll(query)
        XCTAssertEqual(model.selected.count, 4)
        XCTAssertEqual(model.selectedBytes, model.selected.values.reduce(0) { $0 + $1.bytes })
        model.query.clearFilters()
        XCTAssertEqual(model.selected.count, 4)

        let review = try XCTUnwrap(model.review())
        let kept = try XCTUnwrap(review.items.first { $0.origin == "org.example.app" })
        model.clean(try XCTUnwrap(review.removing([kept.id])), appsConfirmed: false, monitor: monitor)
        XCTAssertTrue(model.cleaning)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertEqual(model.report.map(\.failure), [nil, nil, nil])
        XCTAssertTrue(model.report.allSatisfy(\.canRestore))
        XCTAssertTrue(f.fm.fileExists(atPath: kept.path))
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/" + mark + ".key"))
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/" + mark + ".dmg"))
        XCTAssertFalse(model.canReview, "The old scan cannot be used again")

        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertEqual(model.report.map(\.failure), [nil, nil, nil])
        XCTAssertEqual(model.report.map(\.state), [.restored, .restored, .restored])
        XCTAssertEqual(try String(contentsOfFile: f.folder + "/" + mark + ".dmg", encoding: .utf8), "installer")
        XCTAssertEqual(try f.fm.subpathsOfDirectory(atPath: f.home + "/Library/Caches/org.example.app").count, 3)
    }

    func testChangingLimitsTellsWhatLeftTheSelection() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("old.txt", text: "x")
        try f.fm.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -200 * 86400)], ofItemAtPath: f.folder + "/old.txt")
        let model = LibraryModel(home: f.home)
        model.scan()
        try await wait { !model.busy }
        let index = try XCTUnwrap(model.db)
        let page = try await index.candidates(model.query)
        model.select(try XCTUnwrap(page.items.first), true)
        XCTAssertEqual(model.selected.count, 1)
        model.query.criteria.days = 360
        XCTAssertTrue(model.selected.isEmpty)
        XCTAssertEqual(model.selectedBytes, 0)
        XCTAssertNotNil(model.notice)
    }

    /// The person may choose anything of their own in the explorer, folders included, and it comes back whole.
    func testAnyFolderCanBeChosenAndRestored() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let mark = "Trip " + UUID().uuidString
        try f.dir(mark + "/photos")
        try f.file(mark + "/photos/a.txt", text: "a")
        try f.file(mark + "/old.txt", text: "b")
        try f.fm.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -400 * 86400)], ofItemAtPath: f.folder + "/" + mark + "/old.txt")
        let model = LibraryModel(home: f.home)
        let monitor = Monitor()
        model.chosen = [f.folder]
        model.scan()
        try await wait { !model.busy }
        let index = try XCTUnwrap(model.db)
        let level = try await index.children(try XCTUnwrap(model.trail.last).id).items
        let folder = try XCTUnwrap(level.first { $0.name == mark })
        let listed = try await index.candidates(Query()).items
        let old = try XCTUnwrap(listed.first { $0.name == "old.txt" })
        model.select(old, true)
        model.pick(folder, true)
        XCTAssertEqual(Array(model.selected.keys), [folder.id], "What is inside goes with the folder")
        model.select(old, true)
        XCTAssertEqual(model.selected.count, 1)
        XCTAssertNotNil(model.notice)
        model.query.criteria.days = 360
        XCTAssertEqual(model.selected.count, 1, "A choice of the person does not depend on the filters")
        model.clean(try XCTUnwrap(model.review()), appsConfirmed: false, monitor: monitor)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertEqual(model.report.map(\.failure), [nil])
        XCTAssertFalse(f.fm.fileExists(atPath: folder.path))
        // The real Trash is never emptied by a test.
        model.emptyBin(monitor: monitor)
        XCTAssertFalse(model.emptied)
        XCTAssertNotNil(model.emptyProblem)
        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertEqual(try String(contentsOfFile: folder.path + "/photos/a.txt", encoding: .utf8), "a")
    }

    func testDeniedMissingAndCancelledScans() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("closed")
        try f.file("empty")
        try f.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: f.folder + "/closed")
        defer { try? f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.folder + "/closed") }
        let model = LibraryModel(home: f.home)
        model.chosen = [f.folder]
        model.scan()
        try await wait { !model.busy }
        XCTAssertEqual(model.status.denied, 1)
        XCTAssertTrue(model.canReview, "One denial does not prevent the review of the rest")

        model.reset()
        model.chosen = [f.home + "/Library/Caches"]
        model.scan()
        try await wait { !model.busy }
        XCTAssertFalse(model.canReview)
        XCTAssertNotNil(model.errorText)

        model.chosen = [f.folder]
        model.scan()
        model.cancel()
        try await wait { !model.busy }
        XCTAssertTrue(model.status.cancelled)
        XCTAssertFalse(model.canReview)
    }

    func testLinksAreNotAcceptedAsFolders() throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("real")
        try f.fm.createSymbolicLink(atPath: f.folder + "/shortcut", withDestinationPath: f.folder + "/real")
        let model = LibraryModel(home: f.home)
        model.add([URL(fileURLWithPath: f.folder + "/shortcut")])
        XCTAssertTrue(model.extra.isEmpty)
        XCTAssertNotNil(model.errorText)
        model.add([URL(fileURLWithPath: f.folder + "/real", isDirectory: true)])
        XCTAssertEqual(model.extra, [f.folder + "/real"])
        XCTAssertNil(model.errorText)
    }

    // MARK: Metrics

    /// The same numbers read by other means, so that a wrong unit or formula does not go unnoticed.
    func testMetricsAgreeWithTheSystem() throws {
        let volume = try XCTUnwrap(SystemProbe().volume())
        let data = try FileManager.default.attributesOfFileSystem(forPath: "/")
        XCTAssertEqual(volume.total, try XCTUnwrap(data[.systemSize] as? Int64))
        XCTAssertEqual(
            Double(volume.free), Double(try XCTUnwrap(data[.systemFreeSize] as? Int64)), accuracy: 2e9)
        XCTAssertTrue((0...volume.used).contains(volume.purgeable))
        XCTAssertEqual(SystemProbe().read().total, Int64(ProcessInfo.processInfo.physicalMemory))
    }

    func testUpdatingTwiceKeepsTheChart() async throws {
        let monitor = Monitor()
        await monitor.update()
        try await Task.sleep(for: .milliseconds(1100))
        await monitor.update()
        XCTAssertEqual(monitor.history.count, 1)
        await monitor.update()
        XCTAssertNotNil(monitor.reading?.cpu)
        XCTAssertEqual(monitor.history.count, 1)
        XCTAssertNotNil(monitor.disk)
    }

    func testRepeatedCountersKeepTheChart() async throws {
        let monitor = Monitor(system: ScriptedCounters([(10, 90), (40, 160), (40, 160), (90, 210)]))
        await monitor.update(volume: false)
        XCTAssertEqual(monitor.history.count, 0)
        for expected in [30.0, 30, 50] {
            try await Task.sleep(for: .milliseconds(1050))
            await monitor.update(volume: false)
            XCTAssertEqual(try XCTUnwrap(monitor.reading?.cpu), expected, accuracy: 0.001)
        }
        XCTAssertEqual(monitor.history.compactMap(\.cpu), [30, 50])
    }

    /// Between two samples the curve may not suggest a value that was not read.
    func testHistoryCurveStaysBetweenTheSamples() {
        let samples = [(0, 5), (3, 5), (6, 80), (9, 78), (12, 0), (15, 0)].map { CGPoint(x: $0.0, y: $0.1) }
        let rect = CGRect(x: 0, y: 0, width: 150, height: 100)
        let curve = HistoryCurve(samples: samples, top: 100, filled: false).path(in: rect)
        XCTAssertEqual(curve.boundingRect.minY, 20, accuracy: 0.001)
        XCTAssertEqual(curve.boundingRect.maxY, 100, accuracy: 0.001)
        XCTAssertEqual(curve.boundingRect.width, 150, accuracy: 0.001)
        XCTAssertTrue(HistoryCurve(samples: [samples[0]], top: 100, filled: true).path(in: rect).isEmpty)
        // On a shared axis the curve keeps its own place instead of stretching.
        let shared = HistoryCurve(samples: samples, top: 100, filled: false, span: 0...30).path(in: rect)
        XCTAssertEqual(shared.boundingRect.width, 75, accuracy: 0.001)
        XCTAssertTrue(HistoryCurve(samples: [], top: 100, filled: true).path(in: rect).isEmpty)
    }

    /// The curl of a wind line has to stop where the value says: a third of the scale is a quarter turn.
    func testWindLineEndsAtTheValue() throws {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 110)
        func end(_ value: Double) throws -> CGPoint {
            try XCTUnwrap(WindLine(fraction: value, width: 10, lead: 40).path(in: rect).currentPoint)
        }
        let expected = [(0.0, 245, 105), (1.0 / 3, 295, 55), (2.0 / 3, 245, 5), (1.0, 195, 55), (7.0, 195, 55)]
        for (value, x, y) in expected {
            XCTAssertEqual(try end(value).x, CGFloat(x), accuracy: 0.01)
            XCTAssertEqual(try end(value).y, CGFloat(y), accuracy: 0.01)
        }
        let empty = WindLine(fraction: 0, width: 10, lead: 40).path(in: rect).boundingRect
        XCTAssertEqual(empty.minX, 45, accuracy: 0.01)
        XCTAssertEqual(empty.maxX, 245, accuracy: 0.01)
        XCTAssertTrue(WindLine(fraction: 0, curlOnly: true).path(in: rect).isEmpty)
    }

    func testNumbersAndTimesFollowEnglish() throws {
        let morning = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 7, minute: 5, second: 2)))
        XCTAssertEqual(Fmt.time(morning), "07:05:02")
        XCTAssertEqual(Fmt.date(morning), "Mar 9, 2026")
        XCTAssertEqual(Fmt.count(12_345), "12,345")
        XCTAssertEqual(Fmt.bytes(1_500_000), "1.5 MB")
        XCTAssertEqual(Fmt.path("/Users/a/Downloads", home: "/Users/a"), "~/Downloads")
        XCTAssertEqual(Fmt.temperature(61.4), "61\u{00A0}°C")
        XCTAssertEqual(Fmt.temperature(100, fahrenheit: true), "212\u{00A0}°F")
        XCTAssertEqual(Fmt.rpm(1849.6), "1,850\u{00A0}rpm")
        XCTAssertEqual(Fmt.rpm(0), "0\u{00A0}rpm")
        XCTAssertEqual(Fmt.path("/Users/ab/Downloads", home: "/Users/a"), "/Users/ab/Downloads")
    }

    /// A figure that runs may only change the number. The end has to be exactly the text that was asked for.
    func testRollingFigureKeepsTheUnit() throws {
        let size = try XCTUnwrap(RollingFigure.Parts("1,234.56 GB"))
        XCTAssertEqual(size.number, 1234.56)
        XCTAssertEqual(size.text(at: 1234.56), "1,234.56 GB")
        XCTAssertEqual(size.text(at: 10), "10.00 GB")
        XCTAssertEqual(RollingFigure.Parts("97%")?.text(at: 41.6), "42%")
        XCTAssertEqual(RollingFigure.Parts("61\u{00A0}°C")?.text(at: 0), "0\u{00A0}°C")
        XCTAssertNil(RollingFigure.Parts("—"))
    }

    /// A missing file would only show as the system font, or as silence.
    func testFontsAndSoundsAreThereAndAreLight() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Brisa/Resources")
        XCTAssertEqual(Face.register(resources.appendingPathComponent("Fonts")), 5)
        for name in ["Outfit-SemiBold", "Outfit-Medium", "Figtree-Regular", "Figtree-Medium", "Figtree-SemiBold"] {
            XCTAssertEqual(NSFont(name: name, size: 12)?.fontName, name)
        }
        for cue in Cue.allCases {
            let file = resources.appendingPathComponent("Sounds/\(cue.rawValue).wav")
            let sound = try XCTUnwrap(NSSound(contentsOf: file, byReference: false), cue.rawValue)
            XCTAssertTrue((0.05...1.6).contains(sound.duration), cue.rawValue)
        }
    }

    /// Leaves have to stay on the line that carries them.
    func testWindLinePointFollowsThePath() {
        let line = WindLine(fraction: 1, width: 10, lead: 40)
        let size = CGSize(width: 300, height: 110)
        XCTAssertEqual(line.point(at: 0, in: size).x, 45, accuracy: 0.01)
        XCTAssertEqual(line.point(at: 0, in: size).y, 105, accuracy: 0.01)
        XCTAssertEqual(line.point(at: 1, in: size).x, 195, accuracy: 0.01)
        XCTAssertEqual(line.point(at: 1, in: size).y, 55, accuracy: 0.01)
        for step in 1..<20 {
            let point = line.point(at: Double(step) / 20, in: size)
            let outline = line.path(in: CGRect(origin: .zero, size: size))
                .strokedPath(StrokeStyle(lineWidth: 2))
            XCTAssertTrue(outline.contains(point), "\(step)")
        }
    }

    // MARK: Helpers

    private func cache(_ f: Fixture, _ origin: String, files: Int) throws {
        let folder = f.home + "/Library/Caches/" + origin
        try f.fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for i in 0..<files {
            try Data(repeating: 1, count: 20_000).write(to: URL(fileURLWithPath: "\(folder)/data-\(i)"))
        }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), "It did not end in 10 seconds")
    }
}

/// CPU counters given by the test, one pair of busy and idle ticks per reading.
private final class ScriptedCounters: SystemMetricsProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(busy: UInt64, idle: UInt64)]
    init(_ values: [(UInt64, UInt64)]) { self.values = values.map { (busy: $0.0, idle: $0.1) } }
    func read() -> Reading {
        let next = lock.withLock { values.count > 1 ? values.removeFirst() : values[0] }
        return Reading(
            ticks: Ticks(user: next.busy, system: 0, nice: 0, idle: next.idle), ram: nil, total: 1, pressure: nil)
    }
    func volume() -> Volume? { nil }
}
