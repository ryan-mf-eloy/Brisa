import BrisaCore
import XCTest

/// Regressions found in the consolidation review. Everything happens inside a private temporary folder.
@MainActor
final class CleanupTests: XCTestCase {
    private var f: Fixture!

    override func setUp() async throws { f = try Fixture() }
    override func tearDown() async throws { f.clean() }

    private func scan(_ roots: [String]? = nil) async throws -> (FileIndex, Scope, ProgressInfo) {
        let scope = Scope(home: f.home, roots: roots ?? [f.folder])
        let index = try FileIndex()
        let info = try await index.scan(scope, allowed: { _, _ in true })
        return (index, scope, info)
    }

    /// Stands in for the system Trash. Same volume, so the file keeps its identity.
    private func fakeTrash() throws -> (@Sendable (URL) throws -> URL?, URL) {
        let bin = URL(fileURLWithPath: f.home + "/lixeira", isDirectory: true)
        try f.fm.createDirectory(at: bin, withIntermediateDirectories: true)
        return (
            { url in
                let target = bin.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: target)
                return target
            }, bin
        )
    }

    private func service(_ move: @escaping @Sendable (URL) throws -> URL?) -> TrashService {
        TrashService(allowed: { _, _ in true }, move: move)
    }

    // MARK: Search and ordering

    func testSearchIgnoresAccentsCaseAndNormalization() async throws {
        try f.file("RELATÓRIO de março.dmg".decomposedStringWithCanonicalMapping, text: "x")
        let (index, _, _) = try await scan()
        let root = try await index.children(0).items[0].id
        for text in ["RELATÓRIO", "relatório", "relatorio", " MARCO ", "março".decomposedStringWithCanonicalMapping] {
            var query = Query()
            query.text = text
            let found = try await index.candidates(query).count
            let level = try await index.children(root, search: text).count
            XCTAssertEqual(found, 1, text)
            XCTAssertEqual(level, 1, text)
        }
    }

    func testSearchInLevelMatchesNamesOnly() async throws {
        try f.file("a.txt", text: "x")
        try f.file("b.txt", text: "x")
        let (index, _, _) = try await scan()
        let root = try await index.children(0).items[0].id
        let parentName = try await index.children(root, search: "downloads").count
        let name = try await index.children(root, search: "B.TX").items.map(\.name)
        XCTAssertEqual(parentName, 0)
        XCTAssertEqual(name, ["b.txt"])
    }

    func testOrderByNameIgnoresFolder() async throws {
        for path in ["a", "m", "z"] { try f.dir(path) }
        try f.file("a/zebra.dmg", text: "x")
        try f.file("m/Árvore.dmg", text: "x")
        try f.file("z/abelha.dmg", text: "x")
        let (index, _, _) = try await scan()
        var query = Query()
        query.order = .name
        let names = try await index.candidates(query).items.map(\.name)
        XCTAssertEqual(names, ["abelha.dmg", "Árvore.dmg", "zebra.dmg"])
    }

    func testProblemsAreExplainedInPortuguese() async throws {
        let (_, _, info) = try await scan([f.home + "/Applications"])
        XCTAssertEqual(info.issues, [f.home + "/Applications — Local inexistente"])
        XCTAssertEqual(info.denied, 0)
    }

    // MARK: Protection

    func testCredentialsPartialDownloadsAndProjectsAreProtected() async throws {
        for name in ["filme.mkv.crdownload", "vpn.ovpn", "carteira.gpg", "solto"] { try f.file(name) }
        for path in ["projeto/.git", "projeto/modulo", "projeto/vazia", "comum"] { try f.dir(path) }
        for path in ["projeto/modulo/__init__.py", "projeto/pacote.dmg", "comum/vazio"] { try f.file(path) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        XCTAssertEqual(Set(items.filter(\.canSelect).map(\.name)), ["solto", "vazio"])
        let inside = try XCTUnwrap(items.first { $0.name == "__init__.py" })
        XCTAssertTrue(inside.project)
        XCTAssertTrue(inside.impact.contains("projeto"))
        XCTAssertNil(Review(items: [inside], criteria: Criteria(), scope: scope, scan: info))
        let partial = try XCTUnwrap(items.first { $0.name == "filme.mkv.crdownload" })
        XCTAssertTrue(partial.impact.contains("download em andamento"))
    }

    func testSettingsRepositoryAtHomeDoesNotProtectEverything() async throws {
        try f.fm.createDirectory(atPath: f.home + "/.git", withIntermediateDirectories: true)
        try f.file("vazio")
        let (index, _, _) = try await scan([f.home])
        let items = try await index.candidates(Query()).items
        XCTAssertEqual(items.filter(\.canSelect).map(\.name), ["vazio"])
    }

    func testFoldersNamedLikeAppsAreNotApps() async throws {
        let caches = f.home + "/Library/Caches"
        for path in [caches + "/com.exemplo.app/x", f.folder + "/com.exemplo.app/x", f.folder + "/Real.app/Contents"] {
            try f.fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            try Data("1".utf8).write(to: URL(fileURLWithPath: path + "/dado"))
        }
        let (index, _, _) = try await scan([caches, f.folder])
        var query = Query()
        query.category = .apps
        let apps = try await index.candidates(query).items.map(\.name)
        XCTAssertEqual(apps, ["Real.app"])
        query.category = .cache
        let cache = try await index.candidates(query).items
        XCTAssertEqual(cache.map(\.name), ["dado"])
        XCTAssertTrue(cache[0].canSelect)
    }

    // MARK: Grouping and bulk selection

    private func seedCaches() throws -> String {
        let caches = f.home + "/Library/Caches"
        for (folder, count) in [("com.apple.foo", 2), ("org.exemplo.app", 5), ("br.com.outro", 3)] {
            let path = caches + "/" + folder + "/dados"
            try f.fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            for i in 0..<count {
                try Data(repeating: 7, count: 9000).write(to: URL(fileURLWithPath: path + "/\(i)"))
            }
        }
        return caches
    }

    func testCacheGroupsAndSummaryAgreeWithTheList() async throws {
        let caches = try seedCaches()
        try f.file("vazio")
        try f.file("app.dmg", text: "x")
        let (index, _, _) = try await scan([caches, f.folder])
        let groups = try await index.cacheGroups(Query())
        XCTAssertEqual(groups.map(\.origin), ["org.exemplo.app", "br.com.outro", "com.apple.foo"])
        XCTAssertEqual(groups.map(\.tally.count), [5, 3, 2])
        XCTAssertEqual(groups.map(\.tally.eligible), [5, 3, 0])
        XCTAssertEqual(groups[2].tally.eligibleBytes, 0)

        let summary = try await index.summary(Query())
        for category in Category.allCases {
            var query = Query()
            query.category = category
            let all = try await index.candidates(query)
            query.eligibleOnly = true
            let eligible = try await index.candidates(query)
            let tally = try XCTUnwrap(summary[category])
            XCTAssertEqual(tally.count, all.count, category.rawValue)
            XCTAssertEqual(tally.bytes, all.bytes, category.rawValue)
            XCTAssertEqual(tally.eligible, eligible.count, category.rawValue)
            XCTAssertEqual(tally.eligibleBytes, eligible.bytes, category.rawValue)
        }

        var query = Query()
        query.category = .cache
        query.origin = "org.exemplo.app"
        let files = try await index.eligible(query, limit: 100)
        XCTAssertEqual(files.count, 5)
        XCTAssertTrue(files.allSatisfy { $0.origin == "org.exemplo.app" && $0.canSelect })
        let limited = try await index.eligible(query, limit: 2)
        XCTAssertEqual(limited.count, 2)
        query.origin = ""
        let every = try await index.eligible(query, limit: 100)
        XCTAssertEqual(every.count, 8)
        XCTAssertFalse(every.contains { $0.origin.hasPrefix("com.apple.") })
    }

    func testBulkSelectionExcludesPersonalFilesAndApps() {
        XCTAssertEqual(Set(Category.allCases.filter(\.allowsBulkSelection)), [.cache, .empty, .installer])
    }

    func testClearingFiltersKeepsTheLimitsTheUserChose() {
        var query = Query()
        query.criteria.megabytes = 50
        query.criteria.days = 30
        query.category = .large
        query.location = "/x"
        query.text = "y"
        let criteria = query.criteria
        query.clearFilters()
        XCTAssertEqual(query.criteria, criteria)
        XCTAssertEqual(query.category, .all)
        XCTAssertTrue(query.location.isEmpty && query.text.isEmpty)
    }

    // MARK: Moving, stopping and undoing

    func testLastStepCanOnlyRemoveItems() async throws {
        for name in ["a", "b", "c"] { try f.file(name) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let kept = try XCTUnwrap(review.removing([items[0].id]))
        XCTAssertEqual(Set(kept.items.map(\.id)), Set(items.dropFirst().map(\.id)))
        XCTAssertNil(review.removing(Set(items.map(\.id))))
        let (move, bin) = try fakeTrash()
        XCTAssertEqual(service(move).perform(kept, confirmed: true, appsConfirmed: false).count, 2)
        XCTAssertTrue(f.fm.fileExists(atPath: items[0].path))
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: bin.path).count, 2)
    }

    func testStoppingLeavesTheRestUntouched() async throws {
        for i in 0..<5 { try f.file("arquivo-\(i)") }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let (move, bin) = try fakeTrash()
        let moved = { @Sendable in ((try? FileManager.default.contentsOfDirectory(atPath: bin.path)) ?? []).count }
        let report = service(move).perform(
            review, confirmed: true, appsConfirmed: false, stop: { moved() == 2 },
            progress: { done, _ in XCTAssertEqual(done, moved()) })
        XCTAssertEqual(report.filter { $0.state == .moved }.count, 2)
        XCTAssertEqual(report.filter { $0.state == .stopped }.count, 3)
        for outcome in report {
            XCTAssertEqual(f.fm.fileExists(atPath: outcome.item.path), outcome.state == .stopped)
        }
    }

    func testRestoreReturnsTheSameFile() async throws {
        try f.file("nota.dmg", text: "conteúdo original")
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let (move, _) = try fakeTrash()
        let sent = try XCTUnwrap(service(move).perform(review, confirmed: true, appsConfirmed: false).first)
        XCTAssertTrue(sent.canRestore)
        XCTAssertFalse(f.fm.fileExists(atPath: items[0].path))
        let back = TrashService.restore(sent)
        XCTAssertEqual(back.state, .restored)
        XCTAssertNil(back.failure)
        XCTAssertEqual(try String(contentsOfFile: items[0].path, encoding: .utf8), "conteúdo original")
        XCTAssertFalse(back.canRestore)
    }

    func testRestoreWorksWhenTheTrashCannotBeListed() async throws {
        try f.file("nota.dmg", text: "conteúdo")
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let (move, bin) = try fakeTrash()
        let sent = try XCTUnwrap(service(move).perform(review, confirmed: true, appsConfirmed: false).first)
        try f.fm.setAttributes([.posixPermissions: 0o300], ofItemAtPath: bin.path)
        XCTAssertEqual(TrashService.restore(sent).state, .restored)
        XCTAssertTrue(f.fm.fileExists(atPath: items[0].path))
        try f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bin.path)
    }

    func testRestoreNeverReplacesOrAcceptsAnotherFile() async throws {
        for name in ["ocupado", "trocado", "sumiu"] { try f.file(name) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let (move, bin) = try fakeTrash()
        let report = service(move).perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertTrue(report.allSatisfy(\.canRestore))
        try f.file("ocupado", text: "novo arquivo da pessoa")
        // Keep the replaced inode alive so that the file system cannot hand it to the new file.
        try f.fm.moveItem(atPath: bin.path + "/trocado", toPath: f.home + "/guardado")
        try Data("outro".utf8).write(to: bin.appendingPathComponent("trocado"))
        try f.fm.removeItem(at: bin.appendingPathComponent("sumiu"))
        let result = Dictionary(uniqueKeysWithValues: report.map { ($0.item.name, TrashService.restore($0)) })
        XCTAssertTrue(result.values.allSatisfy { $0.state == .moved && $0.failure != nil })
        XCTAssertEqual(try String(contentsOfFile: f.folder + "/ocupado", encoding: .utf8), "novo arquivo da pessoa")
        XCTAssertTrue(f.fm.fileExists(atPath: bin.path + "/ocupado"))
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/trocado"))
        XCTAssertFalse(result["sumiu"]!.canRestore)
        XCTAssertTrue(result["ocupado"]!.canRestore)
    }

    func testReasonsTellTheCasesApart() async throws {
        for name in ["apagado", "editado", "negado", "sem-lixeira", "bloqueado"] { try f.file(name) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        try f.fm.removeItem(atPath: f.folder + "/apagado")
        try f.file("editado", text: "x")
        let service = TrashService(
            allowed: { path, _ in !path.hasSuffix("bloqueado") },
            move: { url in
                throw CocoaError(url.lastPathComponent == "negado" ? .fileWriteNoPermission : .featureUnsupported)
            })
        let report = service.perform(review, confirmed: true, appsConfirmed: false)
        let text = Dictionary(uniqueKeysWithValues: report.map { ($0.item.name, $0.failure ?? "") })
        XCTAssertTrue(report.allSatisfy { $0.state == .refused && !$0.canRestore })
        XCTAssertTrue(text["apagado"]!.contains("não existe mais"))
        XCTAssertTrue(text["editado"]!.contains("alterado"))
        XCTAssertTrue(text["negado"]!.contains("Arquivos e Pastas"))
        XCTAssertTrue(text["sem-lixeira"]!.contains("não oferece Lixeira"))
        XCTAssertTrue(text["bloqueado"]!.contains("em uso"))
        XCTAssertEqual(report.filter(\.denied).map(\.item.name), ["negado"])
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/negado"))
    }
}
