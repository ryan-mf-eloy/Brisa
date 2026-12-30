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
        let info = try await index.scan(scope, allowed: { _, _ in .free })
        return (index, scope, info)
    }

    /// Stands in for the system Trash. Same volume, so the file keeps its identity.
    private func fakeTrash() throws -> (@Sendable (URL) throws -> URL?, URL) {
        let bin = URL(fileURLWithPath: f.home + "/trash", isDirectory: true)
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
        TrashService(allowed: { _, _ in .free }, move: move)
    }

    // MARK: Search and ordering

    func testSearchIgnoresAccentsCaseAndNormalization() async throws {
        try f.file("RÉSUMÉ façade.dmg".decomposedStringWithCanonicalMapping, text: "x")
        let (index, _, _) = try await scan()
        let root = try await index.children(0).items[0].id
        for text in ["RÉSUMÉ", "résumé", "resume", " FACADE ", "façade".decomposedStringWithCanonicalMapping] {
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
        try f.file("m/Éclair.dmg", text: "x")
        try f.file("z/bee.dmg", text: "x")
        let (index, _, _) = try await scan()
        var query = Query()
        query.order = .name
        let names = try await index.candidates(query).items.map(\.name)
        XCTAssertEqual(names, ["bee.dmg", "Éclair.dmg", "zebra.dmg"])
    }

    func testProblemsAreExplainedInEnglish() async throws {
        let (_, _, info) = try await scan([f.home + "/Applications"])
        XCTAssertEqual(info.issues, [f.home + "/Applications — Location not found"])
        XCTAssertEqual(info.denied, 0)
    }

    // MARK: Protection

    /// The person decides about what is theirs. What deserves care says why and never comes as a recommendation.
    func testCredentialsPartialDownloadsAndProjectsCanGoWithAWarning() async throws {
        for name in ["movie.mkv.crdownload", "vpn.ovpn", "wallet.gpg", "loose"] { try f.file(name) }
        for path in ["project/.git", "project/module", "project/hollow", "common"] { try f.dir(path) }
        for path in ["project/module/__init__.py", "project/package.dmg", "common/empty"] { try f.file(path) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        XCTAssertTrue(items.allSatisfy(\.canSelect), "\(items.filter { !$0.canSelect }.map(\.name))")
        func found(_ name: String) throws -> Entry { try XCTUnwrap(items.first { $0.name == name }, name) }
        let expected: [(String, Care, Tier)] = [
            ("loose", .none, .check), ("empty", .none, .check), ("__init__.py", .project, .high),
            ("package.dmg", .project, .high), ("vpn.ovpn", .secret, .high), ("wallet.gpg", .secret, .high),
            ("movie.mkv.crdownload", .partial, .check),
        ]
        for (name, care, tier) in expected {
            XCTAssertEqual(try found(name).care, care, name)
            XCTAssertEqual(try found(name).tier, tier, name)
        }
        XCTAssertTrue(try found("__init__.py").impact.contains("project"))
        XCTAssertTrue(try found("vpn.ovpn").impact.contains("keys or passwords"))
        XCTAssertNotNil(Review(items: [try found("__init__.py")], criteria: Criteria(), scope: scope, scan: info))
    }

    /// Whatever the person asks, these stay: the account, other users, macOS and Brisa.
    func testWhatWouldDamageTheMacOrTheAccountStays() async throws {
        let library = f.home + "/Library"
        for path in ["Keychains", "Mail/V10", "Preferences", "Containers/a", "Application Support/com.apple.TCC", "Caches/org.brisa.app", "Application Support/Brisa/Security"] {
            try f.fm.createDirectory(atPath: library + "/" + path, withIntermediateDirectories: true)
            f.fm.createFile(atPath: library + "/" + path + "/item", contents: nil)
        }
        for path in ["Application Support/Editor", "Developer/Xcode/DerivedData", "Logs/Editor"] {
            try f.fm.createDirectory(atPath: library + "/" + path, withIntermediateDirectories: true)
            f.fm.createFile(atPath: library + "/" + path + "/free", contents: nil)
        }
        let (index, _, _) = try await scan([f.home])
        let items = try await index.candidates(Query(), limit: 100).items
        XCTAssertEqual(items.filter { $0.name == "item" }.count, 7)
        XCTAssertTrue(items.filter { $0.name == "item" }.allSatisfy { !$0.canSelect && $0.care.blocks })
        XCTAssertEqual(items.filter { $0.name == "free" && $0.canSelect }.count, 3)
        XCTAssertEqual(items.first { $0.path.contains("Application Support/Editor") }?.care, .support)
        // The standard folders stay, and so does a folder with something that has to stay inside.
        let home = try await index.children(0).items[0].id
        let top = try await index.children(home).items
        XCTAssertEqual(Set(top.map(\.name)), ["Library", "Downloads"])
        XCTAssertTrue(top.allSatisfy { $0.care == .account && !$0.canSelect })
        let folder = try XCTUnwrap(top.first { $0.name == "Library" })
        let inside = try await index.children(folder.id).items
        XCTAssertFalse(inside.contains(where: \.canSelect))
    }

    /// Git and many tools leave read-only files. They are of the person all the same.
    func testReadOnlyFilesOfThePersonCanGo() async throws {
        try f.dir("Project/.git/objects")
        try f.file("Project/.git/objects/ab12", text: "x")
        try f.dir("Project/module")
        try f.file("Project/module/code", text: "x")
        try f.fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.folder + "/Project/.git/objects/ab12")
        try f.fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: f.folder + "/Project/module")
        defer { try? f.fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.folder + "/Project/module") }
        let (index, _, _) = try await scan()
        let root = try await index.children(0).items[0].id
        let level = try await index.children(root).items
        let project = try XCTUnwrap(level.first { $0.name == "Project" })
        XCTAssertTrue(project.canSelect, project.impact)
        let inside = try await index.children(project.id).items
        XCTAssertTrue(inside.allSatisfy(\.canSelect))
        // What a closed folder holds cannot leave it alone, and says why. Root ignores permissions.
        let module = try XCTUnwrap(inside.first { $0.name == "module" })
        let code = try await index.children(module.id).items[0]
        if geteuid() != 0 { XCTAssertEqual(code.care, .closed) }
    }

    /// What appeared after the scan was never seen by the person, so the folder waits for another scan.
    func testFolderWithSomethingNewIsRefused() async throws {
        try f.dir("trip/photos")
        try f.file("trip/photos/a.jpg", text: "a")
        let (index, scope, info) = try await scan()
        let root = try await index.children(0).items[0].id
        let level = try await index.children(root).items
        let trip = try XCTUnwrap(level.first { $0.name == "trip" })
        let review = try XCTUnwrap(Review(items: [trip], criteria: Criteria(), scope: scope, scan: info, picked: [trip.id]))
        try await Task.sleep(for: .milliseconds(20))
        try f.file("trip/photos/thesis.docx", text: "new")
        let (move, _) = try fakeTrash()
        let result = try XCTUnwrap(service(move).perform(review, confirmed: true, appsConfirmed: false).first)
        XCTAssertEqual(result.state, .refused)
        XCTAssertTrue(result.failure?.contains("changed after the scan") == true)
        XCTAssertTrue(f.fm.fileExists(atPath: trip.path + "/photos/thesis.docx"))
    }

    /// Opening the folder in the Finder before confirming is what a careful person does.
    func testLookingInTheFinderIsNotAChange() async throws {
        try f.dir("trip/photos")
        try f.file("trip/photos/a.jpg", text: "a")
        let (index, scope, info) = try await scan()
        let root = try await index.children(0).items[0].id
        let level = try await index.children(root).items
        let trip = try XCTUnwrap(level.first { $0.name == "trip" })
        let review = try XCTUnwrap(Review(items: [trip], criteria: Criteria(), scope: scope, scan: info, picked: [trip.id]))
        try await Task.sleep(for: .milliseconds(20))
        try f.file("trip/.DS_Store", text: "note")
        try f.file("trip/photos/.DS_Store", text: "note")
        let (move, _) = try fakeTrash()
        let result = try XCTUnwrap(service(move).perform(review, confirmed: true, appsConfirmed: false).first)
        XCTAssertNil(result.failure)
        XCTAssertFalse(f.fm.fileExists(atPath: trip.path))
    }

    /// A folder goes as one thing, only when the person picks it, and comes back as one thing.
    func testPickedFolderGoesWholeAndComesBack() async throws {
        try f.dir("trip/photos")
        try f.file("trip/photos/a.jpg", text: "a")
        try f.file("trip/notes.txt", text: "b")
        let (index, scope, info) = try await scan()
        let root = try await index.children(0).items[0].id
        let level = try await index.children(root).items
        let trip = try XCTUnwrap(level.first { $0.name == "trip" })
        XCTAssertTrue(trip.canSelect)
        XCTAssertEqual(trip.care, .folder)
        let listed = try await index.candidates(Query()).items
        XCTAssertFalse(listed.contains { $0.id == trip.id }, "A folder with content is never suggested")
        XCTAssertNil(Review(items: [trip], criteria: Criteria(), scope: scope, scan: info))
        let review = try XCTUnwrap(Review(items: [trip], criteria: Criteria(), scope: scope, scan: info, picked: [trip.id]))
        let (move, _) = try fakeTrash()
        let sent = try XCTUnwrap(service(move).perform(review, confirmed: true, appsConfirmed: false).first)
        XCTAssertNil(sent.failure)
        XCTAssertFalse(f.fm.fileExists(atPath: trip.path))
        XCTAssertEqual(TrashService.restore(sent).state, .restored)
        XCTAssertEqual(try String(contentsOfFile: trip.path + "/photos/a.jpg", encoding: .utf8), "a")
    }

    func testSettingsRepositoryAtHomeDoesNotProtectEverything() async throws {
        try f.fm.createDirectory(atPath: f.home + "/.git", withIntermediateDirectories: true)
        try f.file("empty")
        let (index, _, _) = try await scan([f.home])
        let items = try await index.candidates(Query()).items
        XCTAssertEqual(items.first { $0.name == "empty" }?.care, Care.none)
    }

    func testFoldersNamedLikeAppsAreNotApps() async throws {
        let caches = f.home + "/Library/Caches"
        for path in [caches + "/com.example.app/x", f.folder + "/com.example.app/x", f.folder + "/Real.app/Contents"] {
            try f.fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            try Data("1".utf8).write(to: URL(fileURLWithPath: path + "/data"))
        }
        let (index, _, _) = try await scan([caches, f.folder])
        var query = Query()
        query.category = .apps
        let apps = try await index.candidates(query).items.map(\.name)
        XCTAssertEqual(apps, ["Real.app"])
        query.category = .cache
        let cache = try await index.candidates(query).items
        XCTAssertEqual(cache.map(\.name), ["data"])
        XCTAssertTrue(cache[0].canSelect)
    }

    // MARK: Grouping and bulk selection

    private func seedCaches() throws -> String {
        let caches = f.home + "/Library/Caches"
        for (folder, count) in [("com.apple.foo", 2), ("org.example.app", 5), ("br.com.other", 3)] {
            let path = caches + "/" + folder + "/data"
            try f.fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            for i in 0..<count {
                try Data(repeating: 7, count: 9000).write(to: URL(fileURLWithPath: path + "/\(i)"))
            }
        }
        return caches
    }

    func testCacheGroupsAndSummaryAgreeWithTheList() async throws {
        let caches = try seedCaches()
        try f.file("empty")
        try f.file("app.dmg", text: "x")
        let (index, _, _) = try await scan([caches, f.folder])
        let groups = try await index.cacheGroups(Query())
        XCTAssertEqual(groups.map(\.origin), ["org.example.app", "br.com.other", "com.apple.foo"])
        XCTAssertEqual(groups.map(\.tally.count), [5, 3, 2])
        XCTAssertEqual(groups.map(\.tally.eligible), [5, 3, 2])
        var recommended = Query()
        recommended.tier = .recommended
        let safe = try await index.cacheGroups(recommended)
        XCTAssertEqual(safe.map(\.origin), ["org.example.app", "br.com.other"], "Caches of Apple are never recommended")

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
        query.origin = "org.example.app"
        let files = try await index.eligible(query, limit: 100)
        XCTAssertEqual(files.count, 5)
        XCTAssertTrue(files.allSatisfy { $0.origin == "org.example.app" && $0.canSelect })
        let limited = try await index.eligible(query, limit: 2)
        XCTAssertEqual(limited.count, 2)
        query.origin = ""
        let every = try await index.eligible(query, limit: 100)
        XCTAssertEqual(every.count, 10)
        XCTAssertTrue(every.filter { $0.origin.hasPrefix("com.apple.") }.allSatisfy { $0.tier == .check && $0.care == .apple })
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
        for i in 0..<5 { try f.file("file-\(i)") }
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
        try f.file("note.dmg", text: "original content")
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
        XCTAssertEqual(try String(contentsOfFile: items[0].path, encoding: .utf8), "original content")
        XCTAssertFalse(back.canRestore)
    }

    func testRestoreWorksWhenTheTrashCannotBeListed() async throws {
        try f.file("note.dmg", text: "content")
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
        for name in ["taken", "swapped", "gone"] { try f.file(name) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        let (move, bin) = try fakeTrash()
        let report = service(move).perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertTrue(report.allSatisfy(\.canRestore))
        try f.file("taken", text: "a new file of the person")
        // Keep the replaced inode alive so that the file system cannot hand it to the new file.
        try f.fm.moveItem(atPath: bin.path + "/swapped", toPath: f.home + "/kept")
        try Data("other".utf8).write(to: bin.appendingPathComponent("swapped"))
        try f.fm.removeItem(at: bin.appendingPathComponent("gone"))
        let result = Dictionary(uniqueKeysWithValues: report.map { ($0.item.name, TrashService.restore($0)) })
        XCTAssertTrue(result.values.allSatisfy { $0.state == .moved && $0.failure != nil })
        XCTAssertEqual(try String(contentsOfFile: f.folder + "/taken", encoding: .utf8), "a new file of the person")
        XCTAssertTrue(f.fm.fileExists(atPath: bin.path + "/taken"))
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/swapped"))
        XCTAssertFalse(result["gone"]!.canRestore)
        XCTAssertTrue(result["taken"]!.canRestore)
    }

    func testReasonsTellTheCasesApart() async throws {
        for name in ["deleted", "edited", "denied", "no-trash", "blocked"] { try f.file(name) }
        let (index, scope, info) = try await scan()
        let items = try await index.candidates(Query()).items
        let review = try XCTUnwrap(Review(items: items, criteria: Criteria(), scope: scope, scan: info))
        try f.fm.removeItem(atPath: f.folder + "/deleted")
        try f.file("edited", text: "x")
        let service = TrashService(
            allowed: { path, _ in path.hasSuffix("blocked") ? .open : .free },
            move: { url in
                throw CocoaError(url.lastPathComponent == "denied" ? .fileWriteNoPermission : .featureUnsupported)
            })
        let report = service.perform(review, confirmed: true, appsConfirmed: false)
        let text = Dictionary(uniqueKeysWithValues: report.map { ($0.item.name, $0.failure ?? "") })
        XCTAssertTrue(report.allSatisfy { $0.state == .refused && !$0.canRestore })
        XCTAssertTrue(text["deleted"]!.contains("no longer here"))
        XCTAssertTrue(text["edited"]!.contains("changed"))
        XCTAssertTrue(text["denied"]!.contains("Files and Folders"))
        XCTAssertTrue(text["no-trash"]!.contains("has no Trash"))
        XCTAssertTrue(text["blocked"]!.contains("still open"))
        XCTAssertEqual(report.filter(\.denied).map(\.item.name), ["denied"])
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/denied"))
    }
}
