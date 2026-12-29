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
        try cache(f, "org.exemplo.app", files: 3)
        try cache(f, "com.apple.exemplo", files: 2)
        try f.file(mark + ".dmg", text: "instalador")
        try f.file(mark + ".key", text: "chave")
        let model = LibraryModel(home: f.home)
        let monitor = Monitor()
        XCTAssertEqual(model.defaults, [f.home + "/Library/Caches", f.folder])
        model.scan()
        try await wait { !model.busy }
        XCTAssertNil(model.errorText)
        XCTAssertTrue(model.canReview)
        XCTAssertTrue(model.selected.isEmpty, "Nada pode vir marcado depois da análise")
        XCTAssertEqual(model.overview?.eligible, 4)
        XCTAssertNil(model.review())

        var query = Query()
        query.category = .cache
        await model.markAll(query)
        XCTAssertEqual(model.markedOrigins, ["org.exemplo.app": 3])
        query.category = .old
        await model.markAll(query)
        XCTAssertEqual(model.selected.count, 3, "Arquivos pessoais não aceitam marcação em massa")
        query.category = .installer
        await model.markAll(query)
        XCTAssertEqual(model.selected.count, 4)
        XCTAssertEqual(model.selectedBytes, model.selected.values.reduce(0) { $0 + $1.bytes })
        model.query.clearFilters()
        XCTAssertEqual(model.selected.count, 4)

        let review = try XCTUnwrap(model.review())
        let kept = try XCTUnwrap(review.items.first { $0.origin == "org.exemplo.app" })
        model.clean(try XCTUnwrap(review.removing([kept.id])), appsConfirmed: false, monitor: monitor)
        XCTAssertTrue(model.cleaning)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertEqual(model.report.map(\.failure), [nil, nil, nil])
        XCTAssertTrue(model.report.allSatisfy(\.canRestore))
        XCTAssertTrue(f.fm.fileExists(atPath: kept.path))
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/" + mark + ".key"))
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/" + mark + ".dmg"))
        XCTAssertFalse(model.canReview, "O inventário antigo não pode ser reutilizado")

        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertEqual(model.report.map(\.failure), [nil, nil, nil])
        XCTAssertEqual(model.report.map(\.state), [.restored, .restored, .restored])
        XCTAssertEqual(try String(contentsOfFile: f.folder + "/" + mark + ".dmg", encoding: .utf8), "instalador")
        XCTAssertEqual(try f.fm.subpathsOfDirectory(atPath: f.home + "/Library/Caches/org.exemplo.app").count, 3)
    }

    func testChangingLimitsTellsWhatLeftTheSelection() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("antigo.txt", text: "x")
        try f.fm.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -200 * 86400)], ofItemAtPath: f.folder + "/antigo.txt")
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

    func testDeniedMissingAndCancelledScans() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("fechada")
        try f.file("vazio")
        try f.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: f.folder + "/fechada")
        defer { try? f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.folder + "/fechada") }
        let model = LibraryModel(home: f.home)
        model.chosen = [f.folder]
        model.scan()
        try await wait { !model.busy }
        XCTAssertEqual(model.status.denied, 1)
        XCTAssertTrue(model.canReview, "Uma negativa não impede a revisão do restante")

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
        try f.fm.createSymbolicLink(atPath: f.folder + "/atalho", withDestinationPath: f.folder + "/real")
        let model = LibraryModel(home: f.home)
        model.add([URL(fileURLWithPath: f.folder + "/atalho")])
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

    func testNumbersAndTimesFollowPortuguese() throws {
        let morning = try XCTUnwrap(
            Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 7, minute: 5, second: 2)))
        XCTAssertEqual(Fmt.time(morning), "07:05:02")
        XCTAssertEqual(Fmt.count(12_345), "12.345")
        XCTAssertEqual(Fmt.bytes(1_500_000), "1,5 MB")
        XCTAssertEqual(Fmt.path("/Users/a/Downloads", home: "/Users/a"), "~/Downloads")
        XCTAssertEqual(Fmt.temperature(61.4), "61\u{00A0}°C")
        XCTAssertEqual(Fmt.temperature(100, fahrenheit: true), "212\u{00A0}°F")
        XCTAssertEqual(Fmt.rpm(1849.6), "1.850\u{00A0}rpm")
        XCTAssertEqual(Fmt.rpm(0), "0\u{00A0}rpm")
        XCTAssertEqual(Fmt.path("/Users/ab/Downloads", home: "/Users/a"), "/Users/ab/Downloads")
    }

    // MARK: Helpers

    private func cache(_ f: Fixture, _ origin: String, files: Int) throws {
        let folder = f.home + "/Library/Caches/" + origin
        try f.fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for i in 0..<files {
            try Data(repeating: 1, count: 20_000).write(to: URL(fileURLWithPath: "\(folder)/dado-\(i)"))
        }
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), "A operação não terminou em 10 segundos")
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
