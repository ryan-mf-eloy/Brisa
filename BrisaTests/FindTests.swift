import AppKit
import BrisaCore
import XCTest

/// Search by name in Cleanup, on real macOS. A disposable home is not in the index of macOS, so it is read folder by
/// folder. One test uses a file of its own in the real personal folder, to ask the index too, and takes it away after.
@MainActor
final class FindTests: XCTestCase {
    func testFindChooseCleanAndUndoWithoutAScan() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let mark = "Voyage " + UUID().uuidString
        try f.dir(mark + "/photos")
        try f.file(mark + "/photos/Águas.jpg", text: "a")
        try f.file("other.txt", text: "b")
        let seeker = Seeker(home: f.home)
        let model = LibraryModel(home: f.home)
        let monitor = Monitor()
        seeker.wanted.text = "aguas"
        try await wait { seeker.stage == .done }
        let photo = try XCTUnwrap(seeker.answer.items.first)
        XCTAssertEqual(photo.entry.name.precomposedStringWithCanonicalMapping, "Águas.jpg")
        XCTAssertEqual(photo.genre, .images)
        XCTAssertTrue(seeker.gaps.isEmpty)
        XCTAssertTrue(model.selected.isEmpty, "Nothing is chosen by itself")
        model.pick(photo.entry, true)
        XCTAssertEqual(model.selected.count, 1)

        seeker.wanted.text = "voyage"
        try await wait { seeker.stage == .done }
        let folder = try XCTUnwrap(seeker.answer.items.first)
        // It is read as soon as it is on screen, so it may be ready already.
        if folder.entry.glance {
            model.pick(folder.entry, true)
            XCTAssertFalse(model.holds(folder.entry), "What was not read whole cannot be chosen")
        }
        let whole = await seeker.whole(folder)
        model.pick(try XCTUnwrap(whole), true)
        XCTAssertEqual(model.selected.values.map(\.name), [mark], "The photo goes with its folder and counts once")
        XCTAssertEqual(model.selectedBytes, whole?.bytes)
        model.pick(photo.entry, true)
        XCTAssertEqual(model.selected.count, 1)
        XCTAssertNotNil(model.notice)

        // No scan was made, and the way to the Trash is the same.
        XCTAssertFalse(model.canReview)
        model.clean(try XCTUnwrap(model.review()), appsConfirmed: false, monitor: monitor)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertEqual(model.report.map(\.failure), [nil])
        XCTAssertFalse(f.fm.fileExists(atPath: folder.path))
        XCTAssertTrue(model.selected.isEmpty)
        seeker.clear()
        seeker.wanted.text = "voyage"
        try await wait { seeker.stage == .done }
        XCTAssertEqual(seeker.answer.total, 0, "What went is not a result any more")
        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertEqual(model.report.map(\.state), [.restored])
        XCTAssertEqual(try String(contentsOfFile: folder.path + "/photos/Águas.jpg", encoding: .utf8), "a")
    }

    /// The same file comes from the scan with one number and from the search with another. It is one file.
    func testTheScanAndTheSearchShareOneSelection() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let mark = UUID().uuidString
        try f.file(mark + ".dmg", text: "installer")
        try f.file("Letter \(mark).txt", text: "letter")
        let model = LibraryModel(home: f.home)
        let seeker = Seeker(home: f.home)
        let monitor = Monitor()
        seeker.wanted.text = "letter"
        try await wait { seeker.stage == .done }
        let letter = try XCTUnwrap(seeker.answer.items.first).entry
        model.pick(letter, true)
        model.chosen = [f.folder]
        model.scan()
        try await wait { !model.busy }
        XCTAssertEqual(model.selected.values.map(\.name), [letter.name], "A scan keeps what the person found")
        let index = try XCTUnwrap(model.db)
        let suggested = try await index.candidates(Query()).items
        XCTAssertEqual(suggested.map(\.name), [mark + ".dmg"])
        model.select(suggested, true)
        seeker.wanted.text = ".dmg"
        try await wait { seeker.stage == .done && seeker.answer.total == 1 }
        let found = try XCTUnwrap(seeker.answer.items.first).entry
        XCTAssertNotEqual(found.id, suggested[0].id)
        XCTAssertTrue(model.holds(found))
        model.pick(found, true)
        XCTAssertEqual(model.selected.count, 2)
        model.pick(found, false)
        XCTAssertFalse(model.holds(suggested[0]), "It leaves from either side")
        XCTAssertEqual(model.selectedBytes, letter.bytes)
        XCTAssertEqual(model.selectedTiers[.check], 0)
        model.pick(found, true)
        let review = try XCTUnwrap(model.review())
        XCTAssertEqual(Set(review.items.map(\.name)), [letter.name, mark + ".dmg"])
        model.clean(review, appsConfirmed: false, monitor: monitor)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertEqual(model.report.map(\.failure), [nil, nil])
        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertEqual(try String(contentsOfFile: f.folder + "/" + mark + ".dmg", encoding: .utf8), "installer")
    }

    func testWhatAnAppLeavesIsShownApart() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let app = f.home + "/Applications/Sketchbook.app"
        func put(_ path: String, _ bytes: Int = 4000) throws {
            let whole = f.home + "/" + path
            try f.fm.createDirectory(atPath: (whole as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: URL(fileURLWithPath: whole))
        }
        try f.fm.createDirectory(atPath: app + "/Contents", withIntermediateDirectories: true)
        let info: NSDictionary = [
            "CFBundleIdentifier": "org.example.sketchbook", "CFBundleName": "Sketchbook", "CFBundlePackageType": "APPL",
        ]
        XCTAssertTrue(info.write(toFile: app + "/Contents/Info.plist", atomically: true))
        try put("Library/Caches/org.example.sketchbook/data")
        try put("Library/Application Support/Sketchbook/drawings.db")
        try put("Library/Preferences/org.example.sketchbook.plist")
        try put("Library/Preferences/com.apple.sketchbook.plist")
        let seeker = Seeker(home: f.home)
        let model = LibraryModel(home: f.home)
        seeker.wanted.text = "sketch"
        try await wait { seeker.stage == .done }
        XCTAssertEqual(seeker.answer.parts.first?.genre, .apps)
        let found = try XCTUnwrap(seeker.answer.items.first)
        XCTAssertEqual(found.path, app)
        await seeker.trace(found)
        try await wait { seeker.remains?.items.allSatisfy { !$0.item.entry.glance } == true }
        let items = try XCTUnwrap(seeker.remains?.items)
        XCTAssertEqual(items.map(\.part), [.cache, .support, .settings])
        XCTAssertTrue(items.allSatisfy(\.item.entry.canSelect))
        XCTAssertEqual(items.map(\.item.entry.tier), [.check, .high, .high])
        XCTAssertTrue(model.selected.isEmpty, "Never chosen by themselves")
        seeker.closeTrace()
        XCTAssertNil(seeker.remains)
    }

    /// A site that a browser turned into an app is called like the real one, and the folders are of the real one.
    func testTheFilesOfAnotherAppWithTheSameNameAreNotShown() async throws {
        let f = try Fixture()
        defer { f.clean() }
        func app(_ path: String, _ id: String) throws {
            try f.fm.createDirectory(atPath: f.home + "/" + path + "/Contents", withIntermediateDirectories: true)
            let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleName": "Chatter", "CFBundlePackageType": "APPL"]
            XCTAssertTrue(info.write(toFile: f.home + "/" + path + "/Contents/Info.plist", atomically: true))
        }
        try app("Applications/Chatter.app", "org.example.chatter")
        try app("Applications/Sites.localized/Chatter.app", "org.example.browser.app.abcd")
        for path in ["Application Support/Chatter", "Caches/org.example.chatter", "Preferences/ByHost"] {
            try f.fm.createDirectory(atPath: f.home + "/Library/" + path, withIntermediateDirectories: true)
        }
        try Data("a".utf8).write(to: URL(fileURLWithPath: f.home + "/Library/Application Support/Chatter/messages"))
        try Data("a".utf8).write(to: URL(fileURLWithPath: f.home + "/Library/Preferences/org.example.browser.app.abcd.plist"))
        let seeker = Seeker(home: f.home)
        seeker.wanted.text = "chatter.app"
        try await wait { seeker.stage == .done }
        let site = try XCTUnwrap(seeker.answer.items.first { $0.path.contains("Sites.localized") })
        await seeker.trace(site)
        XCTAssertEqual(seeker.remains?.items.map(\.item.entry.name), ["org.example.browser.app.abcd.plist"])
        let real = try XCTUnwrap(seeker.answer.items.first { !$0.path.contains("Sites.localized") })
        await seeker.trace(real)
        XCTAssertEqual(seeker.remains?.items.map(\.item.entry.name), ["org.example.chatter"])
        XCTAssertEqual(seeker.remains?.closed, [])
        // A second copy of the same app is not another app with its name.
        try app("Applications/Sites.localized/Chatter.app", "org.example.chatter")
        await seeker.trace(real)
        XCTAssertEqual(seeker.remains?.items.map(\.item.entry.name), ["org.example.chatter", "Chatter"])
    }

    /// A disk that appears inside the personal folder is another disk, as the files of a virtual machine or of a server.
    func testTheWalkStaysOutOfADiskInsideTheFolder() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("Machine")
        try f.file("harbor here.txt", text: "a")
        let image = f.home + "/machine.dmg"
        let make = await Command.run(
            "/usr/bin/hdiutil", ["create", "-size", "8m", "-fs", "HFS+", "-volname", "Machine", image])
        XCTAssertEqual(make.status, 0, make.error)
        let place = f.folder + "/Machine"
        let mount = await Command.run(
            "/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-noautofsck", "-mountpoint", place])
        XCTAssertEqual(mount.status, 0, mount.error)
        try f.dir("Machine/deep")
        try f.file("Machine/deep/harbor there.txt", text: "b")
        let seeker = Seeker(home: f.home)
        seeker.wanted.text = "harbor"
        try await wait { seeker.stage == .done }
        let names = seeker.answer.items.map(\.entry.name)
        seeker.wanted.text = place + " harbor"
        try await wait { seeker.stage == .done }
        let inside = seeker.answer.total
        seeker.wanted.text = "machine"
        try await wait { seeker.stage == .done }
        let disk = seeker.answer.items.first { $0.path == place }?.entry
        let out = await Command.run("/usr/bin/hdiutil", ["detach", place, "-force"])
        XCTAssertEqual(out.status, 0, out.error)
        XCTAssertEqual(names, ["harbor here.txt"])
        XCTAssertEqual(inside, 0)
        XCTAssertEqual(disk?.care, .away)
        XCTAssertEqual(disk?.mayGo, false)
    }

    /// The names that real apps give.
    func testRealAppsTellWhoTheyAre() async throws {
        let editor = AppCard("/System/Applications/TextEdit.app")
        XCTAssertEqual(editor.ids.first, "com.apple.TextEdit")
        XCTAssertTrue(editor.names.contains("TextEdit"))
        let list = await AppCard.installed(NSHomeDirectory(), true)
        print("Apps of this Mac: \(list.count)")
        // The ones of macOS too, because a folder called Music or Notes is theirs.
        XCTAssertTrue(list.contains("/System/Applications/Notes.app"), "Also while Spotlight is off")
        XCTAssertTrue(list.contains("/System/Applications/Utilities/Terminal.app"))
        XCTAssertTrue(list.contains { $0.hasPrefix("/Applications/") })
        XCTAssertEqual(list.count, Set(list).count)
    }

    /// The index of macOS answers about the whole disk before the person ends the word.
    func testTheIndexOfMacOSAnswersAboutTheWholeMac() async throws {
        let on = await Spotlight.isOn()
        guard on else { throw XCTSkip("Spotlight is off on this machine") }
        let seeker = Seeker(home: FileManager.default.homeDirectoryForCurrentUser.path, indexed: true)
        for text in ["safari", "xcode", "safari"] {
            seeker.wanted.text = text
            try await wait(60) { seeker.pace != nil }
            let names = seeker.answer.items.map { $0.entry.name.lowercased() }
            XCTAssertEqual(names.filter { !$0.contains(text) }, [], "The answer of the last question does not stay")
            print("First results for “\(text)”: \(seeker.pace!.first), \(seeker.answer.total) results")
            try await wait(20) { seeker.answer.parts.first?.genre == .apps }
        }
        let app = try XCTUnwrap(seeker.answer.parts.first?.items.first)
        XCTAssertEqual(app.entry.name, "Safari.app")
        XCTAssertFalse(app.entry.mayGo, "Safari belongs to macOS")
        XCTAssertFalse(app.entry.impact.isEmpty)
        // The walk of the folders stops with the question.
        seeker.clear()
        XCTAssertEqual(seeker.stage, .rest)
        XCTAssertEqual(seeker.answer.total, 0)
    }

    func testTheIndexOfMacOSFindsAFileOfTheTest() async throws {
        // The index may take a minute to see a new file.
        executionTimeAllowance = 120
        let on = await Spotlight.isOn()
        guard on else { throw XCTSkip("Spotlight is off on this machine") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let mark = "brisaprobe" + UUID().uuidString.prefix(8).lowercased()
        let folder = home + "/Brisa test " + mark
        let fm = FileManager.default
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: false)
        let bin = try Fixture()
        defer {
            // The folder of this test, by its own Trash and never by the one of the person.
            try? fm.removeItem(atPath: folder)
            bin.clean()
        }
        let file = folder + "/Résumé \(mark).txt"
        try Data("x".utf8).write(to: URL(fileURLWithPath: file))
        let seeker = Seeker(home: home, indexed: true)
        // Before the index knows about it, reading the folder already finds it.
        seeker.wanted.text = folder + " resume"
        try await wait(60) { seeker.stage == .done }
        XCTAssertEqual(seeker.answer.total, 1)
        let item = try XCTUnwrap(seeker.answer.items.first).entry
        XCTAssertTrue(item.canSelect)

        let question = Spotlight.questions(Terms("resume " + mark, home: home), Wanted()).last ?? ""
        let began = ContinuousClock.now
        var seen = [Sighting]()
        while seen.isEmpty && began.duration(to: .now) < .seconds(60) {
            _ = await Command.run("/usr/bin/mdimport", [folder, file])
            seen = await Spotlight.find(question, in: "", limit: 100) ?? []
            if seen.isEmpty { try await Task.sleep(for: .seconds(2)) }
        }
        print("Learned after \(began.duration(to: .now)): \(seen.count)")
        if !seen.isEmpty {
            let expected = file.precomposedStringWithCanonicalMapping
            XCTAssertEqual(seen.map { $0.path.precomposedStringWithCanonicalMapping }, [expected])
            for text in ["resume " + mark, mark + " résumé"] {
                seeker.wanted.text = text
                try await wait(60) { seeker.answer.items.contains { $0.path.hasSuffix(mark + ".txt") } }
            }
        }

        let model = LibraryModel(home: home)
        model.pick(item, true)
        let review = try XCTUnwrap(model.review())
        let target = URL(fileURLWithPath: bin.folder + "/gone.txt")
        let service = TrashService(
            allowed: { _, _ in .free },
            move: { url in
                try FileManager.default.moveItem(at: url, to: target)
                return target
            })
        XCTAssertEqual(service.perform(review, confirmed: true, appsConfirmed: false).map(\.failure), [nil])
        XCTAssertFalse(fm.fileExists(atPath: file))
        seeker.clear()
        try XCTSkipIf(seen.isEmpty, "Spotlight did not learn the new file in time. The rest was checked.")
    }

    /// A person types faster than anybody answers. What is not wanted any more stops, and nothing waits for ever.
    func testQuestionsStopAndGiveUp() async throws {
        guard await Spotlight.isOn() else { throw XCTSkip("Spotlight is off on this machine") }
        let all = "kMDItemFSName == '*e*'cd"
        let began = ContinuousClock.now
        let none = await Spotlight.find(all, in: "", limit: 0, patience: 0)
        XCTAssertNil(none, "Without time there is no answer, and that is not an empty one")
        for _ in 0..<40 {
            let question = Task { await Spotlight.find(all, in: "", limit: 0) }
            try await Task.sleep(for: .milliseconds(5))
            question.cancel()
            let answer = await question.value
            XCTAssertNil(answer)
        }
        XCTAssertLessThan(began.duration(to: .now), .seconds(10))
        // And the next one still answers, also about a folder that did not exist a moment ago.
        let f = try Fixture()
        defer { f.clean() }
        for _ in 0..<10 {
            let apps = await Spotlight.find("kMDItemContentTypeTree == 'com.apple.application'", in: "", limit: 0)
            XCTAssertGreaterThan(apps?.count ?? 0, 10)
            _ = await Spotlight.find(all, in: f.folder, limit: 10, patience: 5)
        }
        let seeker = Seeker(home: FileManager.default.homeDirectoryForCurrentUser.path, indexed: true)
        for letters in ["s", "sa", "saf", "safa", "safar", "safari"] {
            seeker.wanted.text = letters
            try await Task.sleep(for: .milliseconds(110))
        }
        try await wait(30) { seeker.answer.items.first?.entry.name == "Safari.app" }
        seeker.clear()
    }

    /// Only for a machine without the index, as one where the person turned it off: `sudo mdutil -i off /`.
    func testWithoutTheIndexTheFoldersAnswer() async throws {
        let on = await Spotlight.isOn()
        guard !on else { throw XCTSkip("Spotlight is on, and only the person turns it off") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folder = home + "/Brisa test " + UUID().uuidString.prefix(8)
        try FileManager.default.createDirectory(atPath: folder + "/inside", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try Data("x".utf8).write(to: URL(fileURLWithPath: folder + "/inside/Quiet harbor.txt"))
        let seeker = Seeker(home: home, indexed: true)
        seeker.wanted.text = "safari"
        try await wait(60) { seeker.answer.items.contains { $0.entry.name == "Safari.app" } }
        print("Without the index, first results: \(seeker.pace?.first ?? .zero)")
        seeker.wanted.text = "harbor quiet"
        try await wait(120) { seeker.answer.items.contains { $0.entry.name == "Quiet harbor.txt" } }
        print("Without the index, a new file: \(seeker.pace?.first ?? .zero)")
        XCTAssertEqual(seeker.answer.items.first?.entry.name, "Quiet harbor.txt")
        // The person knows why it takes longer.
        try await wait(10) { seeker.gaps.contains(.index) }
        seeker.clear()
    }

    /// How long each question takes on this machine, with and without words.
    func testQuestionsAreFast() async throws {
        let on = await Spotlight.isOn()
        guard on else { throw XCTSkip("Spotlight is off on this machine") }
        var cases = [(String, Wanted)]()
        for text in ["a", "xc", "python", "plist read", ".dmg", "it's \"x\" \\ *"] {
            var wanted = Wanted()
            wanted.text = text
            cases.append((text, wanted))
        }
        for genre in [Genre.apps, .video, .audio] {
            var wanted = Wanted()
            wanted.genre = genre
            cases.append((genre.rawValue, wanted))
        }
        var large = Wanted()
        large.size = .huge
        cases.append(("Over 1 GB", large))
        large.size = .large
        large.age = .year
        cases.append(("Old and large", large))
        for (name, wanted) in cases {
            let terms = Terms(wanted.text, home: "/")
            for question in Spotlight.questions(terms, wanted) {
                let began = ContinuousClock.now
                let list = await Spotlight.find(question, in: "", limit: Hunter.most, largest: terms.words.isEmpty)
                print("Index \(name): \(list.map { "\($0.count)" } ?? "no answer") in \(began.duration(to: .now)) — \(question.prefix(150))")
                XCTAssertLessThan(began.duration(to: .now), .seconds(30), question)
            }
        }
    }

    private func wait(_ seconds: Double = 15, _ done: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 40) where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), "It did not end in \(seconds) seconds")
    }
}
