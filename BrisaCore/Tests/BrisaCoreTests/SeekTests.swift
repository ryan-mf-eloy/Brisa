@testable import BrisaCore
import XCTest

/// Search by name in Cleanup: what matches, in which order, what each result may do and how it joins the selection.
@MainActor
final class SeekTests: XCTestCase {
    private var f: Fixture!
    private var library: String { f.home + "/Library" }

    override func setUp() async throws { f = try Fixture() }
    override func tearDown() async throws { f.clean() }

    private func make(_ path: String, bytes: Int = 10, days: Double = 0) throws {
        let whole = path.hasPrefix("/") ? path : f.home + "/" + path
        try f.fm.createDirectory(atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: whole))
        if days > 0 {
            try f.fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -days * 86400)], ofItemAtPath: whole)
        }
    }
    private func hunter(_ allowed: @escaping ItemCheck = { _, _ in .free }) -> Hunter { Hunter(home: f.home, allowed: allowed) }
    private func terms(_ text: String) -> Terms {
        Terms(text, home: f.home) { path in
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &folder), folder.boolValue,
                let real = realpath(path, nil)
            else { return nil }
            defer { free(real) }
            return String(cString: real)
        }
    }

    /// The whole way of a search without the index of macOS.
    private func search(
        _ text: String, _ hunter: Hunter? = nil, short: Int = 100, change: (inout Wanted) -> Void = { _ in }
    ) async throws -> Answer {
        let hunter = hunter ?? self.hunter()
        var wanted = Wanted()
        wanted.text = text
        change(&wanted)
        let terms = terms(text)
        let turn = await hunter.start(wanted, terms)
        var sights = [Sighting]()
        _ = Stroll(roots: [terms.place.isEmpty ? f.home : terms.place], disks: Disks(home: f.home)).look(
            limit: Hunter.most, takes: { name, folder, isFolder in terms.takes(name, in: folder, isFolder, wanted) },
            found: { sights += $0.map { Sighting($0) } })
        await hunter.add(sights, turn: turn)
        return await hunter.answer(order: wanted.order, short: short, long: 1000)
    }
    private func names(_ answer: Answer) -> [String] { answer.items.map(\.entry.name) }

    // MARK: Words

    func testWordsInAnyOrderWithoutAccentsOrCase() async throws {
        try make("Documents/Relatório de Férias 2024.pdf")
        try make("Documents/ferias.txt")
        try make("Documents/Relatório.pdf")
        for text in ["férias relatório", "RELATORIO ferias", " 2024  relat ", "“férias” *rio*"] {
            let found = try await search(text)
            XCTAssertEqual(names(found), ["Relatório de Férias 2024.pdf"], text)
        }
        let decomposed = try await search("relatório".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(decomposed.total, 2)
        let nothing = try await search("relatorio 2025")
        XCTAssertTrue(nothing.parts.isEmpty && nothing.total == 0 && nothing.waiting.isEmpty)
    }

    func testEndingsAndPlaces() async throws {
        try make("Downloads/Editor.dmg")
        try make("Downloads/Other.pkg")
        try make("Downloads/dmg notes.txt")
        try make("Movies/My trip/day one.mov")
        try make("Movies/My trip/day two.srt")
        try make("day one.txt")
        try make(".zshrc")
        let images = try await search(".dmg")
        XCTAssertEqual(names(images), ["Editor.dmg"])
        let both = try await search("*.dmg .pkg")
        XCTAssertEqual(Set(names(both)), ["Editor.dmg", "Other.pkg"])
        let whole = try await search(".zshrc")
        XCTAssertEqual(names(whole), [".zshrc"])
        // The name of the folder has a space, and the disk says where it ends.
        let place = try await search("~/Movies/My trip")
        XCTAssertEqual(Set(names(place)), ["day one.mov", "day two.srt"])
        for text in ["~/Movies/My trip one", "~/Movies/My trip/one", "~/Movies one .mov", f.home + "/Movies day one"] {
            let found = try await search(text)
            XCTAssertEqual(names(found), ["day one.mov"], text)
        }
        XCTAssertEqual(terms("~/Movies/My trip/").place, f.home + "/Movies/My trip")
        // A folder that does not exist is a part of a path to look for.
        XCTAssertEqual(terms("~/Nowhere/trip").place, f.home)
        XCTAssertEqual(terms("~/Nowhere/trip").words, ["nowhere/trip"])
        let part = try await search("~/trip/day .mov")
        XCTAssertEqual(names(part), ["day one.mov"])
        XCTAssertEqual(terms("~").place, f.home)
        XCTAssertEqual(terms("/").place, "/")
        XCTAssertEqual(terms("~/Movies/../Downloads x").place, f.home + "/Movies")
        XCTAssertTrue(terms(" * . ").isEmpty)
        // A second name for a folder shows what the folder has. The results keep the real place.
        try f.fm.createSymbolicLink(atPath: f.home + "/Films", withDestinationPath: f.home + "/Movies")
        let films = try await search("~/Films one .mov")
        XCTAssertEqual(films.items.map(\.path), [f.home + "/Movies/My trip/day one.mov"])
    }

    func testTheMostLikelyComesFirst() async throws {
        try make("Applications/Notes.app/Contents/Info.plist")
        try make("Documents/notes.txt", days: 400)
        try make("Documents/Meeting notes.txt", days: 400)
        try make("Documents/keynotes.txt", days: 400)
        try make("Documents/Notes/a.txt")
        try make("Library/Application Support/Editor/notes.txt", days: 400)
        try make("Documents/site/node_modules/kit/notes.txt", days: 400)
        let found = try await search("notes")
        XCTAssertEqual(found.parts.map(\.genre), [.apps, .folders, .all])
        XCTAssertEqual(
            found.items.map { $0.path.replacingOccurrences(of: f.home + "/", with: "") },
            [
                "Applications/Notes.app", "Documents/Notes", "Documents/notes.txt", "Library/Application Support/Editor/notes.txt",
                "Documents/site/node_modules/kit/notes.txt", "Documents/Meeting notes.txt", "Documents/keynotes.txt",
            ])
        XCTAssertFalse(names(found).contains("Info.plist"), "What is inside an app is not a result")
        for i in 0..<9 { try f.fm.createDirectory(atPath: f.home + "/Trips/city \(i)", withIntermediateDirectories: true) }
        let alone = try await search("city", short: 5)
        XCTAssertEqual(alone.items.count, 9, "Only folders, so all of them")
        try make("Trips/city map.pdf")
        let mixed = try await search("city", short: 5)
        XCTAssertEqual(mixed.parts.map(\.items.count), [5, 1])
        XCTAssertEqual(mixed.parts.map(\.total), [9, 1])
    }

    // MARK: Filters

    func testKindsFollowTheName() {
        let expected: [(String, Kind, Genre)] = [
            ("Editor.app", .application, .apps), ("com.example.app", .directory, .folders), ("a.PDF", .file, .documents),
            ("a.heic", .file, .images), ("a.mov", .file, .video), ("a.flac", .file, .audio), ("a.dmg", .file, .archives),
            ("a.pkg", .package, .archives), ("Family.photoslibrary", .package, .images), ("Plan.pages", .package, .documents),
            ("Makefile", .file, .others), ("a.zzzz", .file, .others), ("view.ts", .file, .documents),
        ]
        for (name, kind, genre) in expected { XCTAssertEqual(Genre.of(name, kind), genre, name) }
        var seen = [String: Genre]()
        for (genre, words) in Genre.endings {
            for word in words.split(whereSeparator: \.isWhitespace).map(String.init) where word != "ts" {
                XCTAssertNil(seen[word], "\(word) is in \(genre) and \(String(describing: seen[word]))")
                seen[word] = genre
            }
        }
    }

    func testFiltersAloneAreAQuestion() async throws {
        XCTAssertTrue(Wanted().isEmpty)
        try make("Movies/big.mov", bytes: 12_000_000, days: 800)
        try make("Movies/small.mov", bytes: 1000, days: 800)
        try make("Movies/new.mov", bytes: 13_000_000)
        try make("Documents/plan.pdf", bytes: 11_000_000, days: 400)
        let video = try await search("") { $0.genre = .video }
        XCTAssertEqual(names(video), ["new.mov", "big.mov", "small.mov"], "Without words the large ones come first")
        let large = try await search("") {
            $0.genre = .video
            $0.size = .medium
        }
        XCTAssertEqual(names(large), ["new.mov", "big.mov"])
        let every = try await search("") { $0.size = .medium }
        XCTAssertEqual(names(every), ["new.mov", "big.mov", "plan.pdf"])
        let old = try await search("") {
            $0.size = .medium
            $0.age = .year
            $0.order = .oldest
        }
        XCTAssertEqual(names(old), ["big.mov", "plan.pdf"])
        let recent = try await search("") {
            $0.genre = .video
            $0.age = .week
        }
        XCTAssertEqual(names(recent), ["new.mov"])
        let sized = try await search("mov") { $0.order = .size }
        XCTAssertEqual(names(sized), ["new.mov", "big.mov", "small.mov", "Movies"])
    }

    /// The size of a folder is only known after reading it, so the filter waits for it instead of guessing.
    func testFoldersWaitForTheirSize() async throws {
        try make("Projects big/a.bin", bytes: 12_000_000)
        try make("Projects small/a.bin", bytes: 100)
        let hunter = hunter()
        var wanted = Wanted()
        wanted.text = "projects"
        wanted.size = .medium
        let turn = await hunter.start(wanted, terms("projects"))
        await hunter.add([Sighting(f.home + "/Projects big"), Sighting(f.home + "/Projects small")], turn: turn)
        var answer = await hunter.answer(order: .best, short: 5, long: 100)
        XCTAssertTrue(answer.items.isEmpty)
        XCTAssertEqual(answer.waiting.count, 2)
        wanted.size = .any
        for item in try await search("projects", hunter).items {
            XCTAssertTrue(item.entry.glance && !item.entry.canSelect && item.entry.mayGo)
            let entry = await hunter.read(item)
            XCTAssertTrue(try XCTUnwrap(entry).canSelect)
        }
        wanted.size = .medium
        let next = await hunter.start(wanted, terms("projects"))
        await hunter.add([Sighting(f.home + "/Projects big"), Sighting(f.home + "/Projects small")], turn: next)
        answer = await hunter.answer(order: .best, short: 5, long: 100)
        XCTAssertEqual(names(answer), ["Projects big"])
        XCTAssertGreaterThanOrEqual(answer.items[0].entry.bytes, 12_000_000)
    }

    /// A folder nobody touched may hold a file of yesterday, and only reading it tells.
    func testTheDateOfAFolderIsTheOneOfWhatIsInside() async throws {
        try make("Projects old/deep/a.txt", days: 500)
        try make("Projects alive/deep/a.txt", days: 2)
        for name in ["old/deep", "alive/deep", "old", "alive"] {
            try f.fm.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -600 * 86400)], ofItemAtPath: f.home + "/Projects " + name)
        }
        let hunter = hunter()
        let first = try await search("projects", hunter) { $0.age = .year }
        XCTAssertTrue(first.items.isEmpty)
        XCTAssertEqual(first.waiting.count, 2)
        for item in first.waiting { _ = await hunter.read(item) }
        let answer = await hunter.answer(order: .best, short: 5, long: 100)
        XCTAssertEqual(names(answer), ["Projects old"])
        let days = Date().timeIntervalSince(try XCTUnwrap(answer.items.first?.date)) / 86400
        XCTAssertEqual(days, 500, accuracy: 1)
        let recent = try await search("projects", hunter) { $0.age = .week }
        XCTAssertEqual(names(recent), ["Projects alive"], "What was read once is known")
        // Without words, a size is a question about files and apps, not about every folder of the Mac.
        let large = try await search("", hunter) { $0.size = .medium }
        XCTAssertTrue(large.waiting.isEmpty)
    }

    func testALateAnswerIsThrownAway() async throws {
        try make("one.txt")
        let hunter = hunter()
        let first = await hunter.start(Wanted(), terms("one"))
        let second = await hunter.start(Wanted(), terms("two"))
        let late = await hunter.add([Sighting(f.home + "/one.txt")], turn: first)
        XCTAssertNil(late)
        let answer = await hunter.answer(order: .best, short: 5, long: 100)
        XCTAssertEqual(answer.total, 0)
        XCTAssertEqual(answer.turn, second, "The screen knows which question it is about")
        let other = await hunter.add([Sighting(f.home + "/one.txt")], turn: second)
        XCTAssertEqual(other, false, "It does not have the words of the new question")
    }

    // MARK: Protection

    /// A search reaches everything, so the rules decide everything.
    func testWhatTheMacNeedsIsFoundAndStays() async throws {
        for path in [
            "Library/Keychains/target.db", "Library/Mail/target.mbox", "Library/Preferences/com.apple.target.plist",
            "Library/Application Support/com.apple.target/a", "Library/Mobile Documents/target.txt",
            "Library/CloudStorage/Drive/target.txt", "Library/Caches/org.brisa.target/target", "Library/Application Support/Brisa/target.json", "../outside target.txt",
        ] { try make(path) }
        defer { try? f.fm.removeItem(atPath: (f.home as NSString).deletingLastPathComponent + "/outside target.txt") }
        try make("Documents/target.txt")
        try f.fm.createSymbolicLink(atPath: f.home + "/target link", withDestinationPath: f.home + "/Documents")
        let hunter = hunter()
        let turn = await hunter.start(Wanted(), terms("target"))
        let expected: [(String, Care)] = [
            (library + "/Keychains/target.db", .account), (library + "/Mail/target.mbox", .account),
            (library + "/Preferences/com.apple.target.plist", .account),
            (library + "/Application Support/com.apple.target", .account),
            (library + "/Mobile Documents/target.txt", .cloud), (library + "/CloudStorage/Drive/target.txt", .cloud),
            (library + "/Caches/org.brisa.target", .brisa), (library + "/Application Support/Brisa/target.json", .brisa),
            (f.home + "/target link", .link),
            ((f.home as NSString).deletingLastPathComponent + "/outside target.txt", .system),
        ]
        await hunter.add(expected.map { Sighting($0.0) } + [Sighting(f.home + "/Documents/target.txt")], turn: turn)
        let items = await hunter.answer(order: .best, short: 100, long: 100).items
        XCTAssertEqual(items.count, expected.count + 1)
        for (path, care) in expected {
            let item = try XCTUnwrap(items.first { $0.path == path }, path)
            // The temporary folder of a Mac is in /private, which other programs use too.
            XCTAssertTrue(item.entry.care == care || (care == .system && item.entry.care == .tools), "\(path) \(item.entry.care)")
            XCTAssertFalse(item.entry.canSelect || item.entry.mayGo, path)
            XCTAssertEqual(item.entry.tier, .protected)
            XCTAssertFalse(item.entry.impact.isEmpty)
        }
        XCTAssertTrue(items.first { $0.path.hasSuffix("/Documents/target.txt") }!.entry.canSelect)
    }

    func testTheFoldersEverybodyHasStay() async throws {
        for name in ["Library", "Documents", "Pictures", "Applications", ".Trash"] {
            try f.fm.createDirectory(atPath: f.home + "/" + name, withIntermediateDirectories: true)
        }
        let inspector = Inspector(home: f.home, allowed: { _, _ in .free })
        var memory = inspector.memory()
        let above = (f.home as NSString).deletingLastPathComponent
        let places = ["", "/Library", "/Documents", "/Downloads", "/Pictures", "/Applications", "/.Trash"].map { f.home + $0 }
        for path in places + [above, "/usr", "/etc"] {
            let entry = try XCTUnwrap(inspector.glance(path, id: -1, memory: &memory), path)
            XCTAssertFalse(entry.mayGo, path)
            XCTAssertNil(inspector.read(path, id: -1), "What stays is not read")
        }
        XCTAssertEqual(inspector.glance(f.home, id: -1, memory: &memory)?.care, .account)
        XCTAssertNil(inspector.glance("/", id: -1, memory: &memory))
        XCTAssertNil(inspector.glance(f.home + "/nothing", id: -1, memory: &memory))
        XCTAssertNil(inspector.glance(f.home + "/../" + "x", id: -1, memory: &memory))
        XCTAssertEqual(Inspector.plain("/System/Volumes/Data/Users/a/b"), "/Users/a/b")
    }

    func testNothingIsReachedThroughALinkOrInsideAnApp() async throws {
        try make("Documents/real/target.txt")
        try make("Applications/Tool.app/Contents/target.txt")
        try make("Pictures/Family.photoslibrary/originals/target.jpg")
        try f.fm.createSymbolicLink(atPath: f.home + "/way", withDestinationPath: f.home + "/Documents/real")
        let hunter = hunter()
        let turn = await hunter.start(Wanted(), terms("target"))
        await hunter.add(
            [
                "/way/target.txt", "/Applications/Tool.app/Contents/target.txt",
                "/Pictures/Family.photoslibrary/originals/target.jpg",
            ].map { Sighting(f.home + $0) }, turn: turn)
        let items = await hunter.answer(order: .best, short: 100, long: 100).items
        XCTAssertEqual(items.map(\.entry.care), [.link])
        let found = try await search("target")
        XCTAssertEqual(names(found), ["target.txt"])
        XCTAssertTrue(found.items[0].path.hasSuffix("/Documents/real/target.txt"))
    }

    func testTheSameRulesOfAScan() async throws {
        for path in [
            "Downloads/Project/.git/config", "Downloads/Project/code.py", "Downloads/key.p12", "Downloads/a.dmg", "Downloads/empty",
            "Library/Caches/org.example.app/data", "Library/Caches/com.apple.example/data", "Downloads/Demo.app/Contents/a",
            "Downloads/Dropbox/shared.txt", "Library/Application Support/Editor/state", "Library/Preferences/org.example.app.plist",
        ] { try make(path, bytes: path.hasSuffix("empty") ? 0 : 10) }
        let index = try FileIndex()
        _ = try await index.scan(Scope(home: f.home, roots: [f.home]), allowed: { _, _ in .free })
        var checked = 0
        let top = try await index.children(0).items
        var queue = top
        while let folder = queue.popLast() {
            for item in try await index.children(folder.id).items {
                if item.kind == .directory { queue.append(item) }
                let inspector = Inspector(home: f.home, allowed: { _, _ in .free })
                var memory = inspector.memory()
                let glance = try XCTUnwrap(inspector.glance(item.path, id: -1, memory: &memory), item.path)
                let entry = glance.glance ? try XCTUnwrap(inspector.read(item.path, id: -1), item.path) : glance
                XCTAssertEqual(entry.kind, item.kind, item.path)
                // The scan counts a cache by its files, and here its folder is one item with the same advice.
                let cache = item.kind == .directory && item.path.contains("/Library/Caches/")
                XCTAssertEqual(entry.tier, cache ? .check : item.tier, item.path)
                XCTAssertEqual(entry.canSelect, item.canSelect, item.path)
                if item.canSelect {
                    XCTAssertEqual(entry.care, item.care, item.path)
                    XCTAssertEqual(entry.bytes, item.bytes, item.path)
                    if !cache { XCTAssertEqual(entry.origin, item.origin, item.path) }
                    XCTAssertEqual(entry.installer, item.installer, item.path)
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 20)
    }

    func testAFolderWithSomethingThatStaysCannotGoWhole() async throws {
        try make("Documents/Tools/org.txt")
        try make("Documents/Tools/Brisa.app/Contents/a")
        let hunter = hunter { path, kind in kind == .application ? .blocked : .free }
        let tools = try await search("tools", hunter)
        let item = try XCTUnwrap(tools.items.first)
        XCTAssertTrue(item.entry.glance)
        let read = await hunter.read(item)
        XCTAssertEqual(read?.care, .contains)
        XCTAssertEqual(read?.canSelect, false)
        // The answer keeps what was learned.
        let again = await hunter.answer(order: .best, short: 5, long: 5).items.first
        XCTAssertEqual(again?.entry.care, .contains)
        XCTAssertEqual(again?.id, item.id)
    }

    // MARK: Selection and moving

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
    private func whole(_ text: String, _ hunter: Hunter) async throws -> Entry {
        let answer = try await search(text, hunter)
        let item = try XCTUnwrap(answer.items.first, text)
        guard item.entry.glance else { return item.entry }
        let entry = await hunter.read(item)
        return try XCTUnwrap(entry)
    }

    /// What a scan suggested and what a search found go in one review, each once.
    func testBothOriginsGoTogetherAndCountOnce() async throws {
        try make("Downloads/a.dmg")
        try make("Documents/Trip/photo.jpg", bytes: 5000)
        try make("Documents/Trip/day.txt")
        try make("Documents/loose.txt")
        let scope = Scope(home: f.home, roots: [f.folder])
        let index = try FileIndex()
        let scan = try await index.scan(scope, allowed: { _, _ in .free })
        let suggested = try await index.candidates(Query()).items
        XCTAssertEqual(suggested.map(\.name), ["a.dmg"])
        let hunter = hunter()
        let trip = try await whole("trip", hunter)
        let photo = try await whole("photo", hunter)
        let twice = try await whole("a.dmg", hunter)
        let loose = try await whole("loose", hunter)
        let all = suggested + [photo, trip, twice, loose]
        let picked = Set([photo, trip, twice, loose].map(\.id))
        XCTAssertNil(Review(items: all, criteria: Criteria(), scope: scope, scan: scan), "Only what the person picked")
        let review = try XCTUnwrap(Review(items: all, criteria: Criteria(), scope: scope, scan: scan, picked: picked))
        XCTAssertEqual(review.items.map(\.name), ["a.dmg", "Trip", "loose.txt"])
        XCTAssertEqual(review.bytes, suggested[0].bytes + trip.bytes + loose.bytes)
        let (move, bin) = try fakeTrash()
        let service = TrashService(allowed: { _, _ in .free }, move: move)
        let report = service.perform(review, confirmed: true, appsConfirmed: false)
        XCTAssertEqual(report.map(\.failure), [nil, nil, nil])
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: bin.path).sorted(), ["Trip", "a.dmg", "loose.txt"])
        for outcome in report { XCTAssertEqual(TrashService.restore(outcome).state, .restored) }
        XCTAssertTrue(f.fm.fileExists(atPath: f.home + "/Documents/Trip/photo.jpg"))
        // A search needs no scan before it.
        XCTAssertNotNil(Review(items: [loose], criteria: Criteria(), scope: scope, scan: ProgressInfo(), picked: [loose.id]))
        XCTAssertNil(Review(items: suggested, criteria: Criteria(), scope: scope, scan: ProgressInfo(), picked: Set(suggested.map(\.id))))
    }

    /// Everything is asked again at the moment of moving, also what is above the item.
    func testWhatChangedAfterTheSearchStays() async throws {
        for name in ["edited", "swapped", "moved/inside", "bundle/inner", "ok"] { try make("Documents/\(name).txt") }
        try make("Documents/Box/a.txt")
        let hunter = hunter()
        var items = [Entry]()
        for text in ["edited", "swapped", "inside", "inner", "ok", "box"] { items.append(try await whole(text, hunter)) }
        let docs = f.home + "/Documents"
        try await Task.sleep(for: .milliseconds(20))
        try make("Documents/edited.txt", bytes: 99)
        try f.fm.moveItem(atPath: docs + "/swapped.txt", toPath: f.home + "/kept")
        try make("Documents/swapped.txt")
        try f.fm.moveItem(atPath: docs + "/moved", toPath: f.home + "/elsewhere")
        try f.fm.createSymbolicLink(atPath: docs + "/moved", withDestinationPath: f.home + "/elsewhere")
        try make("Documents/Box/new.txt")
        // The folder became an app meanwhile, so its inside is not a file of the person any more.
        try f.fm.createDirectory(atPath: docs + "/bundle.app/Contents", withIntermediateDirectories: true)
        let review = try XCTUnwrap(
            Review(items: items, criteria: Criteria(), scope: f.scope, scan: ProgressInfo(), picked: Set(items.map(\.id))))
        let (move, bin) = try fakeTrash()
        let report = TrashService(allowed: { _, _ in .free }, move: move).perform(review, confirmed: true, appsConfirmed: false)
        let result = Dictionary(uniqueKeysWithValues: report.map { ($0.item.name, $0) })
        for name in ["edited.txt", "swapped.txt", "inside.txt", "Box"] {
            XCTAssertEqual(result[name]?.state, .refused, name)
            XCTAssertNotNil(result[name]?.failure)
        }
        XCTAssertEqual(result["ok.txt"]?.state, .moved)
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: bin.path).sorted(), ["inner.txt", "ok.txt"])
        XCTAssertTrue(f.fm.fileExists(atPath: f.home + "/elsewhere/inside.txt"))
    }

    // MARK: Walk

    func testTheWalkFindsHiddenThingsAndKnowsWhereToStop() throws {
        for path in [".config/target", "Documents/.target", "Documents/target", "Documents/.git/target", "Skip/target", ".hidden/a/b/target"] {
            try make(path)
        }
        try f.fm.createSymbolicLink(atPath: f.home + "/loop", withDestinationPath: f.home)
        func walk(_ stroll: Stroll, limit: Int = 100) -> ([String], Stroll.Pass) {
            var found = [String]()
            let pass = stroll.look(limit: limit, takes: { name, _, _ in name.contains("target") }, found: { found += $0 })
            return (found.map { String($0.dropFirst(f.home.count + 1)) }, pass)
        }
        let disks = Disks(home: f.home)
        let (all, pass) = walk(Stroll(roots: [f.home], skip: [f.home + "/Skip"], disks: disks))
        XCTAssertEqual(Set(all), [".config/target", "Documents/.target", "Documents/target", ".hidden/a/b/target"])
        XCTAssertFalse(pass.full)
        XCTAssertEqual(all.last, ".hidden/a/b/target", "Near names come first")
        let (few, short) = walk(Stroll(roots: [f.home], disks: disks), limit: 2)
        XCTAssertEqual(few.count, 2)
        XCTAssertTrue(short.full)
        XCTAssertEqual(walk(Stroll(roots: [f.home + "/nothing"], disks: disks)).1.names, 0)
    }

    /// Files of a virtual machine or of a server may appear inside the personal folder. They are not of this Mac, and a
    /// server that is gone never answers.
    func testTheWalkStaysOnTheDisksOfThisMac() async throws {
        for path in ["Server/target", "Server/deep/target", "Box/target", "Documents/target"] { try make(path) }
        func walk(_ disks: Disks) -> ([String], Stroll.Pass) {
            var found = [String]()
            let pass = Stroll(roots: [f.home], disks: disks).look(
                limit: 100, takes: { name, _, _ in name == "target" || name == "Server" }, found: { found += $0 })
            return (found.map { String($0.dropFirst(f.home.count + 1)) }.sorted(), pass)
        }
        let real = Disks(home: f.home)
        XCTAssertFalse(real.devices.isEmpty)
        XCTAssertFalse(real.away.contains { Scope.inside(f.home, $0) }, "The disk of the person is not another one")
        let mixed = Disks(devices: real.devices, away: [f.home + "/Box"], remote: [f.home + "/Server"])
        let (some, pass) = walk(mixed)
        XCTAssertEqual(some, ["Documents/target", "Server"], "The place is known by its name, and nothing inside is read")
        XCTAssertEqual(pass.away, 2)
        // A disk that nobody announced is known by its number.
        let (none, strange) = walk(Disks(devices: [-7]))
        XCTAssertEqual(none, [])
        XCTAssertEqual(strange.away, 1)
        XCTAssertEqual(strange.names, 0)

        let inspector = Inspector(home: f.home, allowed: { _, _ in .free })
        var memory = Inspector.Memory(mixed)
        let far = try XCTUnwrap(inspector.glance(f.home + "/Server/nobody was asked", id: -1, memory: &memory))
        XCTAssertEqual(far.care, .away)
        XCTAssertFalse(far.mayGo)
        XCTAssertEqual(inspector.glance(f.home + "/Documents/target", id: -1, memory: &memory)?.canSelect, true)
    }

    // MARK: Leftovers

    func testLeftoversBelongToTheAppAndToNobodyElse() async throws {
        let id = "com.example.Editor"
        let own = [
            "Caches/com.example.Editor", "Caches/com.example.Editor.helper", "Application Support/Editor",
            "Preferences/com.example.Editor.plist", "Preferences/ByHost/com.example.Editor.0A1B2C3D-1111-2222-3333-444455556666.plist",
            "Saved Application State/com.example.Editor.savedState", "Containers/com.example.Editor", "Containers/com.example.Editor.Share",
            "Group Containers/ABCDE12345.com.example.shared", "HTTPStorages/com.example.Editor.binarycookies", "Logs/Editor",
            "LaunchAgents/com.example.Editor.updater.plist", "Application Support/Example/Editor",
        ]
        let foreign = [
            "Caches/com.example.EditorPro", "Caches/com.example.Editor.beta", "Application Support/Editor Pro", "Caches/com.apple.Editor",
            "Preferences/com.example.plist", "Preferences/Editor.plist", "Group Containers/ABCDE12345.com.other", "Application Support/Example/Viewer",
        ]
        for name in own + foreign { try make("Library/\(name)/a") }
        let found = Leftovers.find(
            ids: [id, id + ".Share"], names: ["Editor"], groups: ["ABCDE12345.com.example.shared"],
            others: ["com.example.Editor.beta", "com.example.EditorPro", "com.other"], home: f.home).items
        XCTAssertEqual(Set(found.map { String($0.path.dropFirst(library.count + 1)) }), Set(own))
        XCTAssertEqual(found.first { $0.path.hasSuffix("Editor.plist") }?.part, .settings)
        XCTAssertTrue(Leftovers.find(ids: [], names: [], home: f.home).items.isEmpty)

        let judged = await hunter().traces(found)
        XCTAssertEqual(judged.count, own.count)
        XCTAssertEqual(judged.filter { !$0.item.entry.mayGo }.map(\.item.path), [])
        XCTAssertEqual(Leftovers.owner("group.com.example.x.savedState"), "group.com.example.x")
        // Whole is the only way for the folder of an app, with everything that is inside it.
        let inspector = Inspector(home: f.home, allowed: { _, _ in .free })
        for trace in judged {
            let read = trace.item.entry.glance ? inspector.read(trace.item.path, id: -1) : trace.item.entry
            XCTAssertEqual(read?.canSelect, true, "\(trace.item.path) \(String(describing: read?.care))")
        }
    }

    /// Not every part of macOS says Apple in its name. The names come from the Library of a new Mac.
    func testPartsOfMacOSWithoutTheNameOfAppleStay() async throws {
        let parts = [
            "Group Containers/group.is.workflow.my.app/a", "Group Containers/group.is.workflow.shortcuts/a",
            "Group Containers/group.tvappservices.container/a", "Application Support/Animoji/a",
            "Application Support/ControlCenter/a", "Application Support/identityservicesd/a", "Preferences/loginwindow.plist",
        ]
        for path in parts + ["Group Containers/group.com.example/a", "Application Support/Editor/a"] { try make("Library/" + path) }
        let inspector = Inspector(home: f.home, allowed: { _, _ in .free })
        var memory = inspector.memory()
        for path in parts {
            for place in [path, path.replacingOccurrences(of: "/a", with: "")] {
                XCTAssertEqual(inspector.glance(library + "/" + place, id: -1, memory: &memory)?.mayGo, false, place)
            }
        }
        // The same in a deep scan.
        let index = try FileIndex()
        _ = try await index.scan(Scope(home: f.home, roots: [f.home]), allowed: { _, _ in .free })
        var free = [String]()
        var queue = try await index.children(0).items
        while let folder = queue.popLast() {
            for item in try await index.children(folder.id).items {
                if item.canSelect { free.append(String(item.path.dropFirst(library.count + 1))) }
                if item.kind == .directory { queue.append(item) }
            }
        }
        XCTAssertEqual(
            Set(free), ["Group Containers/group.com.example", "Application Support/Editor", "Application Support/Editor/a"])
    }

    /// Without having looked everywhere, nobody can say that nothing was left.
    func testFoldersThatDoNotOpenAreNotTakenForEmptyOnes() throws {
        try make("Library/Preferences/com.example.other.plist")
        func find() -> Remainder { Leftovers.find(ids: ["com.example.editor"], names: ["Editor"], home: f.home) }
        XCTAssertEqual(find(), Remainder(), "A folder that does not exist has nothing")
        // Something is there and does not open as a folder, whoever asks.
        try make("Library/Cookies")
        XCTAssertEqual(find().closed, ["Cookies"])
        try f.fm.createDirectory(atPath: library + "/Containers", withIntermediateDirectories: true)
        try f.fm.createDirectory(atPath: library + "/Application Support/Example", withIntermediateDirectories: true)
        let shut = [library + "/Containers", library + "/Application Support/Example"]
        for path in shut { try f.fm.setAttributes([.posixPermissions: 0], ofItemAtPath: path) }
        defer { for path in shut { try? f.fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) } }
        // Root opens everything.
        guard geteuid() != 0 else { return }
        XCTAssertEqual(find().closed, ["Containers", "Cookies", "Application Support/Example"])
        XCTAssertTrue(find().items.isEmpty)
    }

    /// A site that a browser turned into an app may be called as a real one.
    func testANameThatTwoAppsHaveSaysNothing() throws {
        try make("Library/Application Support/Slack/messages.db")
        try make("Library/Caches/Slack/data")
        try make("Library/Preferences/com.browser.app.abcd.plist")
        let site = ["com.browser.app.abcd"]
        func paths(_ taken: Set<String>) -> [String] {
            let found = Leftovers.find(
                ids: site, names: ["Slack"], others: ["com.tinyspeck.slackmacgap"], taken: taken, home: f.home)
            return found.items.map { String($0.path.dropFirst(library.count + 1)) }
        }
        XCTAssertEqual(paths(["SLACK", "Other"]), ["Preferences/com.browser.app.abcd.plist"])
        XCTAssertEqual(paths(["Other"]).count, 3, "The only one with this name")
    }

    /// The door for the settings of one app opens for nothing else.
    func testOnlyTheItemOfOneAppMayLeaveTheClosedFolders() throws {
        let expected: [(String, Care)] = [
            ("preferences/com.example.a.plist", .support), ("preferences/byhost/com.example.a.plist", .support),
            ("preferences/com.apple.dock.plist", .account), ("preferences/.globalpreferences.plist", .account),
            ("preferences/loginwindow.plist", .account), ("preferences/org.cups.printingprefs.plist", .account),
            ("preferences/org.brisa.brisa.plist", .brisa), ("preferences/byhost", .account), ("containers/com.example.a", .support),
            ("containers/com.example.a/data", .closed), ("containers/com.apple.a/data", .account), ("group containers/group.com.apple.notes", .account),
            ("group containers/243lu875e5.groups.com.apple.podcasts", .account), ("keychains/com.example.a", .account),
            ("group containers/group.is.workflow.my.app", .account), ("group containers/group.is.workflow.shortcuts", .account),
            ("group containers/group.tvappservices.container", .account), ("containers/is.workflow.my.app", .account),
            ("application scripts/group.is.workflow.my.app", .account), ("preferences/edu.mit.kerberos.plist", .account),
            ("preferences/this.workflow.a.plist", .support), ("mail/com.example.a", .account), ("launchagents/com.example.a.plist", .support),
        ]
        for (path, care) in expected {
            XCTAssertEqual(Leftovers.care(["library"] + path.split(separator: "/").map(String.init)), care, path)
        }
    }

    /// Letters arrive faster than answers. This is the time of the part that is not the index of macOS.
    func testThousandsOfNamesInAMoment() async throws {
        for folder in 0..<40 {
            try f.dir("batch \(folder)")
            for i in 0..<250 { f.fm.createFile(atPath: f.folder + "/batch \(folder)/item \(i) of \(folder).txt", contents: nil) }
        }
        let began = ContinuousClock.now
        let found = try await search("item 24")
        let spent = began.duration(to: .now)
        print("Search of 10,000 names: \(spent), \(found.total) results")
        XCTAssertGreaterThan(found.total, 300)
        XCTAssertLessThan(spent, .seconds(3))
    }
}
