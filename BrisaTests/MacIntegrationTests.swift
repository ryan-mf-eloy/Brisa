import BrisaCore
import Foundation
import XCTest

@MainActor
final class MacIntegrationTests: XCTestCase {
    func testRealSystemSamples() async throws {
        let system = SystemProbe()
        let first = system.read()
        try await Task.sleep(for: .milliseconds(400))
        var second = system.read()
        // The system may repeat the last counters for a moment. They may never go back.
        for _ in 0..<10 where second.ticks == first.ticks {
            try await Task.sleep(for: .milliseconds(400))
            second = system.read()
        }
        let value = try XCTUnwrap(
            second.ticks?.percent(since: first.ticks),
            "\(String(describing: first.ticks)) → \(String(describing: second.ticks))")
        XCTAssertTrue((0...100).contains(value))
        let used = try XCTUnwrap(second.ram)
        XCTAssertTrue((1...second.total).contains(used))
        let volume = try XCTUnwrap(system.volume())
        XCTAssertEqual(volume.used + volume.free, volume.total)
        let mine = ProcessInfo.processInfo.processIdentifier
        XCTAssertTrue(ProcessProbe().read().0.contains { $0.id.pid == mine && $0.bytes > 0 })
    }

    func testTrashAndRestoreOnlyOurFixture() async throws {
        let fm = FileManager.default
        let root = try realTemporaryDirectory().appendingPathComponent("Brisa-" + UUID().uuidString, isDirectory: true)
        let downloads = root.appendingPathComponent("Downloads", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let test = downloads.appendingPathComponent(UUID().uuidString + ".dmg")
        let payload = Data("Arquivo de teste do Brisa".utf8)
        try payload.write(to: test, options: .withoutOverwriting)
        let scope = Scope(home: root.path, roots: [downloads.path])
        let index = try FileIndex()
        let status = try await index.scan(scope)
        let page = try await index.candidates(Query())
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(item.path, test.path)
        let review = try XCTUnwrap(Review(items: [item], criteria: Criteria(), scope: scope, scan: status))
        let service = TrashService(allowed: { path, _ in path == test.path }) { url in
            guard url.path == test.path else { throw CocoaError(.fileWriteNoPermission) }
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            let returned = try XCTUnwrap(trashed) as URL
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            try FileManager.default.moveItem(at: returned, to: test)
            return nil
        }
        let outcome = service.perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertEqual(outcome.count, 1)
        XCTAssertNil(outcome.first?.failure)
        XCTAssertEqual(try Data(contentsOf: test), payload)
    }
}
