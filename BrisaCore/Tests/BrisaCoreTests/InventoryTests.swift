import BrisaCore
import XCTest

/// `resolvingSymlinksInPath` drops `/private` on macOS and leaves `/var`, which is a link. Brisa refuses links.
func realTemporaryDirectory() throws -> URL {
    let path = FileManager.default.temporaryDirectory.path
    guard let real = realpath(path, nil) else { throw CocoaError(.fileNoSuchFile) }
    defer { free(real) }
    return URL(fileURLWithPath: String(cString: real), isDirectory: true)
}

struct Fixture {
    let home: String
    let folder: String
    let fm = FileManager.default
    var scope: Scope { Scope(home: home, roots: [folder]) }
    init() throws {
        let root = try realTemporaryDirectory().appendingPathComponent(UUID().uuidString)
        home = root.path
        folder = root.appendingPathComponent("Downloads").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }
    func file(_ name: String, text: String = "") throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: folder + "/" + name))
    }
    func dir(_ path: String) throws {
        try fm.createDirectory(atPath: folder + "/" + path, withIntermediateDirectories: true)
    }
    func clean() { try? fm.removeItem(atPath: home) }
}

@MainActor
final class InventoryTests: XCTestCase {
    func testGraphAndCategories() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("vazia")
        try f.dir("oculta")
        try f.file("oculta/.item")
        try f.file("dado.dmg", text: String(repeating: "abc", count: 400000))
        try f.fm.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: f.folder + "/dado.dmg")
        let db = try FileIndex()
        let result = try await db.scan(Scope(home: f.home, roots: [f.folder, f.folder + "/oculta", f.folder]))
        var query = Query()
        query.criteria.megabytes = 1
        let all = try await db.candidates(query)
        let root = try await db.children(0)
        XCTAssertEqual(root.count, 1)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all.bytes, result.bytes)
        let item = try XCTUnwrap(all.items.first { $0.name == "dado.dmg" })
        XCTAssertEqual(Set(item.reasons(query.criteria)), [.installer, .old, .large])
        XCTAssertTrue(all.items.first { $0.name == "vazia" }!.canSelect)
        XCTAssertFalse(all.items.first { $0.name == ".item" }!.canSelect)
        let arcs = try await db.arcs(parent: 0, total: result.bytes)
        XCTAssertEqual(arcs.filter { $0.level == 0 }.reduce(0) { $0 + $1.bytes }, result.bytes)
        let trail = try await db.trail(to: item)
        XCTAssertEqual(trail.map(\.name), ["Downloads", "dado.dmg"])
        query.category = .empty
        let page = try await db.candidates(query, offset: 1, limit: 1)
        XCTAssertEqual(page.count, 2)
        XCTAssertEqual(page.items.count, 1)
        query.text = "%' OR 1=1"
        let none = try await db.candidates(query)
        XCTAssertEqual(none.count, 0)
    }

    func testLinksAndReplacement() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("pasta")
        try f.file("pasta/vazio")
        try f.file("real", text: "conteúdo")
        try f.fm.linkItem(atPath: f.folder + "/real", toPath: f.folder + "/outra")
        try f.fm.createSymbolicLink(atPath: f.folder + "/link", withDestinationPath: f.home)
        let db = try FileIndex()
        let scan = try await db.scan(f.scope)
        let roots = try await db.children(0)
        let list = try await db.children(roots.items[0].id)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.items.filter { $0.kind == .file }.count, 1)
        XCTAssertFalse(list.items.first { $0.kind == .file }!.canSelect)
        let items = try await db.candidates(Query())
        let review = try XCTUnwrap(Review(items: items.items, criteria: Criteria(), scope: f.scope, scan: scan))
        try f.fm.moveItem(atPath: f.folder + "/pasta", toPath: f.home + "/fora")
        try f.fm.createSymbolicLink(atPath: f.folder + "/pasta", withDestinationPath: f.home + "/fora")
        let service = TrashService(allowed: { _, _ in true }, move: { _ in
                XCTFail("link seguido")
                return nil
            })
        XCTAssertNotNil(service.perform(review, confirmed: true, appsConfirmed: false).first?.failure)
        XCTAssertTrue(f.fm.fileExists(atPath: f.home + "/fora/vazio"))
    }

    func testRevalidationAndSeparateFailures() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("ok")
        try f.file("erro")
        try f.file("alterado")
        try f.dir("pasta")
        let db = try FileIndex()
        let scan = try await db.scan(f.scope)
        let items = try await db.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items + items, criteria: Criteria(), scope: f.scope, scan: scan))
        XCTAssertEqual(review.items.count, 4)
        try f.file("alterado", text: "novo")
        try f.file("pasta/novo")
        let destination = URL(fileURLWithPath: f.home).appendingPathComponent("lixeira-de-teste")
        let service = TrashService(
            allowed: { _, _ in true },
            move: { url in
                if url.lastPathComponent == "erro" { throw CocoaError(.fileWriteNoPermission) }
                XCTAssertEqual(url.lastPathComponent, "ok")
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            })
        XCTAssertTrue(service.perform(review, confirmed: false, appsConfirmed: false).isEmpty)
        XCTAssertFalse(f.fm.fileExists(atPath: destination.path))
        let report = service.perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertEqual(report.filter { $0.failure != nil }.count, 3)
        XCTAssertTrue(f.fm.fileExists(atPath: destination.path))
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/pasta/novo"))
    }

    func testPermissionsAndCancellation() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("candidato")
        try f.dir("restrita")
        let path = f.folder + "/restrita"
        try f.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        defer { try? f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }
        let db = try FileIndex()
        let result = try await db.scan(f.scope)
        if getuid() != 0 { XCTAssertGreaterThan(result.denied, 0) }
        let index = try FileIndex()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await index.scan(f.scope)
        }
        let cancelled = try await task.value
        XCTAssertTrue(cancelled.cancelled)
        let items = try await db.candidates(Query()).items
        XCTAssertNil(Review(items: items, criteria: Criteria(), scope: f.scope, scan: cancelled))
    }

    func testApplicationsAndCaches() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let apps = f.home + "/Applications"
        let cache = f.home + "/Library/Caches"
        for path in [apps + "/Test.app/Contents", cache + "/com.apple.foo", cache + "/org.example.test"] {
            try f.fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            try Data("123".utf8).write(to: URL(fileURLWithPath: path + "/a"))
        }
        let db = try FileIndex()
        let scope = Scope(home: f.home, roots: [apps, cache])
        let result = try await db.scan(scope, allowed: { _, _ in true })
        let items = try await db.candidates(Query()).items
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.filter(\.canSelect).count, 2)
        let app = try XCTUnwrap(items.first { $0.kind == .application })
        let review = try XCTUnwrap(Review(items: [app], criteria: Criteria(), scope: scope, scan: result))
        let service = TrashService(allowed: { _, _ in false }, move: { _ in
                XCTFail("app bloqueado")
                return nil
            })
        XCTAssertTrue(service.perform(review, confirmed: true, appsConfirmed: false).isEmpty)
        XCTAssertNotNil(service.perform(review, confirmed: true, appsConfirmed: true).first?.failure)
    }

    func testCancellationAfterWorkBegins() async throws {
        let f = try Fixture()
        defer { f.clean() }
        for i in 1...350 { try f.file("amostra-\(i)") }
        let db = try FileIndex()
        let scope = f.scope
        let scan = try await Task.detached {
            try await db.scan(
                scope,
                progress: { status in
                    if status.visited >= 256 { withUnsafeCurrentTask { $0?.cancel() } }
                })
        }.value
        XCTAssertTrue(scan.cancelled)
        XCTAssertGreaterThanOrEqual(scan.visited, 256)
        XCTAssertLessThan(scan.visited, 351)
        let partial = try await db.candidates(Query())
        XCTAssertFalse(partial.items.isEmpty)
        XCTAssertNil(Review(items: partial.items, criteria: Criteria(), scope: scope, scan: scan))
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.folder).count, 350)
    }

    func testProtectedPathsCustomScopesAndInstaller() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("dados.pem")
        try f.file("instalador.pkg", text: "teste")
        try f.file("recente", text: "não é candidato")
        try f.dir("Library/Keychains")
        try f.file("Library/Keychains/antigo")
        try f.dir("Demo.app/Contents")
        try f.file("Demo.app/Contents/arquivo")
        try f.dir("projeto/.git")
        try f.file("projeto/.git/config")
        let db = try FileIndex()
        let scan = try await db.scan(f.scope)
        let all = try await db.candidates(Query())
        XCTAssertEqual(all.items.filter(\.canSelect).map(\.name), ["instalador.pkg"])
        XCTAssertFalse(all.items.contains { $0.name == "arquivo" || $0.name == "recente" })
        XCTAssertNil(Review(items: all.items, criteria: Criteria(), scope: f.scope, scan: scan))
        var query = Query()
        query.eligibleOnly = true
        query.location = "/"
        let filtered = try await db.candidates(query)
        XCTAssertEqual(filtered.count, 1)
        query.location = f.folder + "/sub"
        let hidden = try await db.candidates(query)
        XCTAssertEqual(hidden.count, 0)
        XCTAssertFalse(f.scope.includes(f.folder + "-outra/arquivo"))
        XCTAssertTrue(Scope(home: f.home, roots: [f.folder + "/../outra"]).roots.isEmpty)
    }

    func testManySiblingsRemainAvailableInList() async throws {
        let f = try Fixture()
        defer { f.clean() }
        for i in 1...212 { try f.file("arquivo-\(i).dmg", text: String(repeating: "X", count: 8192)) }
        let db = try FileIndex()
        let result = try await db.scan(f.scope)
        let root = try await db.children(0)
        let id = try XCTUnwrap(root.items.first?.id)
        let page = try await db.children(id, offset: 200)
        XCTAssertEqual(page.count, 212)
        XCTAssertEqual(page.items.count, 12)
        let arcs = try await db.arcs(parent: id, total: result.bytes)
        XCTAssertEqual(arcs.reduce(0) { $0 + $1.bytes }, result.bytes)
        if result.bytes > 0 {
            XCTAssertTrue(arcs.contains { $0.entry == nil })
            XCTAssertEqual(arcs.last?.end ?? 0, 1, accuracy: 0.00001)
        }
    }

    func testMissingRootsAreNotReportedAsSuccessfulZero() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let db = try FileIndex()
        let result = try await db.scan(Scope(home: f.home, roots: [f.home + "/Library/Caches"]))
        XCTAssertFalse(result.cacheRead)
        XCTAssertEqual(result.readableRoots, 0)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertNotNil(result.finished)
    }
}
