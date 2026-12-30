import CSQLite
import XCTest

@testable import BrisaCore

/// The quarantine, what the person trusts, the memory of the scan, what arrives and the lists of Apple. Only files made here.
final class ProtectionTests: XCTestCase {
    private let empty = MalwareRules("")
    private func finding(_ path: String) -> Finding { Finding(path: path, name: "Test", level: .malware, reason: "x", harm: .sample) }
    private func mode(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1 }

    // MARK: Quarantine

    private func locker(_ f: Fixture) -> Locker { Locker(f.home + "/quarantine", shared: f.home + "/shared", home: f.home, own: "/Applications/Brisa.app") }
    private func shell(_ script: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
    /// A note written by a program of the person, with something beside it.
    private func forge(_ locker: Locker, _ original: String, mode: Int, elevated: Bool, in store: String) throws -> Kept {
        let kept = Kept(id: UUID(), original: original, finding: finding(original), date: Date(), bytes: 1, folder: false, mode: mode, elevated: elevated, origin: [])
        let box = store + "/" + kept.id.uuidString
        try FileManager.default.createDirectory(atPath: box, withIntermediateDirectories: true)
        try JSONEncoder().encode(kept).write(to: URL(fileURLWithPath: box + "/note.json"))
        try "planted".write(toFile: box + "/item", atomically: true, encoding: .utf8)
        return kept
    }

    /// The quarantine of the person can be changed by any program of the person. Nothing written there may become an order
    /// for the administrator, or put an impossible permission back.
    func testAForgedNoteIsNotAnOrder() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        let bad = try forge(locker, "/private/etc/zshenv", mode: 0o4755, elevated: true, in: locker.folder)
        let daemon = try forge(locker, "/Library/LaunchDaemons/x.plist", mode: 0o4755, elevated: true, in: locker.folder)
        let system = try forge(locker, "/usr/bin/true", mode: 0o644, elevated: false, in: locker.folder)
        XCTAssertEqual(locker.list(), [])
        for kept in [bad, system] {
            XCTAssertThrowsError(try locker.script(restores: kept))
            XCTAssertThrowsError(try locker.script(takes: kept))
            XCTAssertThrowsError(try locker.restore(kept))
        }
        // Even asked by hand, the script never looks at the folder of the person, and never gives the right to act as another.
        let script = try locker.script(restores: daemon)
        XCTAssertFalse(script.contains(locker.folder))
        XCTAssertTrue(script.contains("chmod 755 \"$box/item\""))
        XCTAssertNotEqual(try shell(script), 0)
        // Of the person: whatever the note says, it is a possible permission and nothing ends.
        for (mode, want) in [(-1, 0o777), (0o4755, 0o755), (Int.max, 0o777), (Int.min, 0)] {
            let kept = try forge(locker, f.folder + "/back", mode: mode, elevated: false, in: locker.folder)
            XCTAssertEqual(locker.list(), [kept])
            try locker.restore(kept)
            XCTAssertEqual(self.mode(f.folder + "/back"), want)
            try f.fm.removeItem(atPath: f.folder + "/back")
        }
        // The item became a link: what it shows is another file, and stays as it is.
        try f.file("victim", text: "x")
        chmod(f.folder + "/victim", 0o600)
        let linked = try forge(locker, f.folder + "/back", mode: 0o777, elevated: false, in: locker.folder)
        try f.fm.removeItem(atPath: locker.place(linked))
        try f.fm.createSymbolicLink(atPath: locker.place(linked), withDestinationPath: f.folder + "/victim")
        XCTAssertThrowsError(try locker.restore(linked)) { XCTAssertEqual($0 as? LockerError, .linked) }
        XCTAssertEqual(mode(f.folder + "/victim"), 0o600)
    }

    /// What is of the administrator, with the scripts that the password opens. They need the administrator here too.
    func testScriptsOfTheAdministrator() throws {
        guard getuid() == 0 else { throw XCTSkip("Only the administrator can write there") }
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        let path = f.folder + "/it's; touch oops $(touch oops).plist"
        /// Of another account, so that it is not of the person of the test.
        func plant(_ path: String, _ text: String = "x") throws {
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            chmod(path, 0o4755)
            chown(path, 12345, 12345)
            chmod(path, 0o4755)
        }
        try plant(path)
        let first = Finding(path: path, name: "Test", level: .malware, reason: "x", evidence: ["Bad", "Came from example.com", "Arrived on Monday"])
        let kept = try locker.prepare(path, first, origin: ["Came from example.com"])
        XCTAssertTrue(kept.elevated)
        XCTAssertThrowsError(try locker.take(kept), "It never enters the folder of the person")
        XCTAssertEqual(try shell(locker.script(takes: kept, services: [Locker.Service(target: "system/x", file: path)], force: true)), 0)
        XCTAssertFalse(f.fm.fileExists(atPath: path))
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/oops"))
        let listed = try XCTUnwrap(locker.list().first)
        XCTAssertEqual(listed.original, path)
        XCTAssertEqual(mode(locker.place(listed)), 0)
        XCTAssertEqual(mode(f.home + "/shared/Quarantine"), 0o755)
        XCTAssertEqual(listed.finding.evidence, ["Bad"], "Everybody can read this note, so the site stays out")
        XCTAssertEqual(listed.origin, [])
        // Back, only when the place is free, and without the right to act as another user.
        try plant(path, "other")
        XCTAssertNotEqual(try shell(locker.script(restores: listed)), 0)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "other")
        XCTAssertEqual(mode(locker.place(listed)), 0)
        try f.fm.removeItem(atPath: path)
        XCTAssertEqual(try shell(locker.script(restores: listed)), 0)
        XCTAssertEqual(mode(path), 0o755)
        XCTAssertEqual(locker.list(), [])
        // To the Trash: with one password it becomes of the person, and stays in the list until it leaves.
        let again = try locker.prepare(path, first)
        XCTAssertEqual(try shell(locker.script(takes: again)), 0)
        XCTAssertNil(locker.unwrap(again), "Not before the password")
        XCTAssertEqual(try shell(locker.script(releases: again, to: 12345)), 0)
        XCTAssertEqual(locker.list().map(\.id), [again.id])
        let out = try XCTUnwrap(locker.unwrap(again))
        XCTAssertEqual((out as NSString).lastPathComponent, (path as NSString).lastPathComponent)
        XCTAssertEqual(try f.fm.attributesOfItem(atPath: out)[.ownerAccountID] as? NSNumber, 12345)
        XCTAssertEqual(mode(out), 0o600)
        XCTAssertThrowsError(try locker.script(restores: again), "The person could have changed it") { XCTAssertEqual($0 as? LockerError, .leaving) }
        try f.fm.removeItem(atPath: out)
        XCTAssertEqual(locker.list(), [])
        // The next one cleans the empty folder of the last one.
        try plant(path)
        let last = try locker.prepare(path, first)
        XCTAssertEqual(try shell(locker.script(takes: last)), 0)
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.home + "/shared/Quarantine"), [last.id.uuidString])
        // Somebody else wrote the note, or can write it: it is not believed.
        let note = f.home + "/shared/Quarantine/" + last.id.uuidString + "/note.json"
        chown(note, 12345, 12345)
        XCTAssertEqual(locker.list(), [])
        chown(note, 0, 0)
        XCTAssertEqual(locker.list().count, 1)
        chmod(f.home + "/shared/Quarantine", 0o777)
        XCTAssertEqual(locker.list(), [])
        _ = try forge(locker, "/Library/LaunchDaemons/x.plist", mode: 0o644, elevated: false, in: f.home + "/shared/Quarantine")
        chmod(f.home + "/shared/Quarantine", 0o755)
        XCTAssertEqual(locker.list().map(\.id), [last.id])
    }

    /// Between the question and the password somebody puts a link in the way. Another file never pays for it.
    func testALinkInTheWayStopsTheAdministrator() throws {
        guard getuid() == 0 else { throw XCTSkip("Only the administrator can write there") }
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        func setUp() throws -> Kept {
            for name in ["place", "aside", "important"] { try? f.fm.removeItem(atPath: f.folder + "/" + name) }
            try f.dir("place")
            try f.dir("important")
            for path in ["place/x", "important/x"] {
                try f.file(path, text: path)
                chmod(f.folder + "/" + path, 0o644)
                chown(f.folder + "/" + path, 12345, 12345)
            }
            return try locker.prepare(f.folder + "/place/x", finding(f.folder + "/place/x"))
        }
        func swap() throws {
            try f.fm.moveItem(atPath: f.folder + "/place", toPath: f.folder + "/aside")
            try f.fm.createSymbolicLink(atPath: f.folder + "/place", withDestinationPath: f.folder + "/important")
        }
        func isWhole() throws -> Bool { try mode(f.folder + "/important/x") == 0o644 && String(contentsOfFile: f.folder + "/important/x", encoding: .utf8) == "important/x" }
        // The folder.
        var kept = try setUp()
        try swap()
        XCTAssertNotEqual(try shell(locker.script(takes: kept)), 0)
        XCTAssertTrue(try isWhole())
        XCTAssertEqual(locker.list(), [])
        // The file itself.
        kept = try setUp()
        try f.fm.removeItem(atPath: f.folder + "/place/x")
        try f.fm.createSymbolicLink(atPath: f.folder + "/place/x", withDestinationPath: f.folder + "/important/x")
        XCTAssertNotEqual(try shell(locker.script(takes: kept)), 0)
        XCTAssertTrue(try isWhole())
        // On the way back: the folder, and a link to a folder with the name of the file.
        kept = try setUp()
        XCTAssertEqual(try shell(locker.script(takes: kept)), 0)
        try f.fm.removeItem(atPath: f.folder + "/important/x")
        try swap()
        XCTAssertNotEqual(try shell(locker.script(restores: kept)), 0)
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.folder + "/important"), [])
        try f.fm.removeItem(atPath: f.folder + "/place")
        try f.fm.moveItem(atPath: f.folder + "/aside", toPath: f.folder + "/place")
        try f.fm.createSymbolicLink(atPath: f.folder + "/place/x", withDestinationPath: f.folder + "/important")
        XCTAssertNotEqual(try shell(locker.script(restores: kept)), 0)
        // The same link, put there after the script looked: `mv` alone may not enter it.
        let blind = try locker.script(restores: kept).split(separator: "\n").filter { !$0.contains("Another item is already") }.joined(separator: "\n")
        XCTAssertNotEqual(try shell(blind), 0)
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.folder + "/important"), [])
        XCTAssertEqual(mode(locker.place(kept)), 0, "It stays closed")
        // The quarantine of the administrator itself may not be a link.
        try f.fm.moveItem(atPath: f.home + "/shared", toPath: f.home + "/moved")
        try f.fm.createSymbolicLink(atPath: f.home + "/shared", withDestinationPath: f.home + "/moved")
        XCTAssertNotEqual(try shell(locker.script(restores: kept)), 0)
        XCTAssertEqual(locker.list(), [])
    }

    /// Brisa ended between giving the name back and the Trash. The item is still in the list, and is closed again.
    func testNothingIsLostOnTheWayToTheTrash() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        for name in ["evil.sh", "note.json"] {
            try f.file(name, text: "x")
            chmod(f.folder + "/" + name, 0o755)
            let kept = try locker.prepare(f.folder + "/" + name, finding("x"))
            try locker.take(kept)
            let named = try XCTUnwrap(locker.unwrap(kept))
            XCTAssertEqual(mode(named), 0o755)
            XCTAssertEqual(locker.list(), [kept], "Still in the list, with its own name")
            XCTAssertTrue(locker.isLeaving(kept))
            locker.mend()
            XCTAssertEqual(mode(locker.place(kept)), 0)
            XCTAssertFalse(locker.isLeaving(kept))
            try locker.restore(kept)
            XCTAssertEqual(mode(f.folder + "/" + name), 0o755)
        }
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: locker.folder), [])
    }

    func testQuarantineTakesTheWayToRunAndGivesEverythingBack() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        try f.dir("Bad.app/Contents/MacOS")
        try f.file("Bad.app/Contents/MacOS/Bad", text: "#!/bin/sh\n")
        chmod(f.folder + "/Bad.app/Contents/MacOS/Bad", 0o755)
        try f.file("it's “odd” $(x).sh", text: "echo")
        for (path, was) in [(f.folder + "/Bad.app", 0o755), (f.folder + "/it's “odd” $(x).sh", 0o640)] {
            chmod(path, mode_t(was))
            let kept = try locker.prepare(path, finding(path), origin: ["example.com"])
            XCTAssertFalse(kept.elevated)
            try locker.take(kept)
            XCTAssertFalse(f.fm.fileExists(atPath: path))
            XCTAssertEqual(mode(locker.place(kept)), 0, "Neither runs nor opens")
            XCTAssertEqual(mode(locker.folder), 0o700)
            XCTAssertEqual(locker.list().map(\.original), [path])
            XCTAssertEqual(locker.list().first?.origin, ["example.com"])
            // Something took its place meanwhile. Nothing is replaced.
            try "other".write(toFile: path, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try locker.restore(kept)) { XCTAssertEqual($0 as? LockerError, .occupied) }
            XCTAssertEqual(mode(locker.place(kept)), 0, "It stays closed")
            try f.fm.removeItem(atPath: path)
            try locker.restore(kept)
            XCTAssertEqual(mode(path), was)
            XCTAssertEqual(locker.list(), [])
            XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: locker.folder), [])
        }
        XCTAssertEqual(mode(f.folder + "/Bad.app/Contents/MacOS/Bad"), 0o755, "Inside, everything is as it was")
    }

    func testQuarantineRefusesWhatItShould() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = locker(f)
        let home = "/Users/me"
        for path in ["/System/x", "/usr/bin/true", "/etc/hosts", home, "/Users", "/Applications", home + "/Library", home + "/Downloads", "/Library/LaunchDaemons", "/Applications/Brisa.app", "/a/../b", "relative"] {
            XCTAssertFalse(Locker.allows(path, home: home, own: "/Applications/Brisa.app"), path)
        }
        for path in ["/Applications/Bad.app", home + "/Downloads/x", "/Library/LaunchDaemons/x.plist", "/private/tmp/x", home + "/.x"] {
            XCTAssertTrue(Locker.allows(path, home: home, own: "/Applications/Brisa.app"), path)
        }
        try f.file("real", text: "x")
        try f.fm.createSymbolicLink(atPath: f.folder + "/link", withDestinationPath: f.folder + "/real")
        XCTAssertThrowsError(try locker.prepare(f.folder + "/link", finding("x"))) { XCTAssertEqual($0 as? LockerError, .linked) }
        XCTAssertThrowsError(try locker.prepare(f.folder + "/missing", finding("x"))) { XCTAssertEqual($0 as? LockerError, .gone) }
        // It goes away between the look and the move. No empty folder stays behind.
        let kept = try locker.prepare(f.folder + "/real", finding("x"))
        try f.fm.removeItem(atPath: f.folder + "/real")
        XCTAssertThrowsError(try locker.take(kept)) { XCTAssertEqual($0 as? LockerError, .gone) }
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: locker.folder), [])
        // Its folder is gone when it wants to come back.
        try f.dir("a")
        try f.file("a/b", text: "x")
        let other = try locker.prepare(f.folder + "/a/b", finding("x"))
        try locker.take(other)
        try f.fm.removeItem(atPath: f.folder + "/a")
        XCTAssertThrowsError(try locker.restore(other)) { XCTAssertEqual($0 as? LockerError, .noFolder) }
        XCTAssertEqual(locker.list().count, 1)
        // A note that somebody changed is not believed.
        try "{}".write(toFile: locker.folder + "/" + other.id.uuidString + "/note.json", atomically: true, encoding: .utf8)
        XCTAssertEqual(locker.list(), [])
    }

    /// For the machine of the validation, which runs them with `sudo` on the real folders of the Mac.
    func testScriptsForTheRealFolders() throws {
        guard let folder = ProcessInfo.processInfo.environment["BRISA_SCRIPTS"] else { throw XCTSkip("Only when asked") }
        let path = "/Library/LaunchDaemons/org.brisa.test.plist"
        let locker = Locker(folder + "/quarantine", shared: Locker.system, home: "/Users/nobody", own: nil)
        guard let id = ProcessInfo.processInfo.environment["BRISA_KEPT"] else {
            let kept = Kept(id: UUID(), original: path, finding: finding(path), date: Date(), bytes: 1, folder: false, mode: 0o644, elevated: true, origin: [])
            let service = Locker.Service(target: "system/org.brisa.test", file: path)
            try locker.script(takes: kept, services: [service], force: true).write(toFile: folder + "/take.sh", atomically: true, encoding: .utf8)
            try locker.script(restores: kept).write(toFile: folder + "/restore.sh", atomically: true, encoding: .utf8)
            try locker.script(releases: kept, to: getuid()).write(toFile: folder + "/release.sh", atomically: true, encoding: .utf8)
            return
        }
        // After the script, without the administrator: it is in the list, and nobody of the person can change it.
        let kept = try XCTUnwrap(locker.list().first { $0.original == path })
        print("Kept: \(kept.id) \(locker.place(kept)) leaving \(locker.isLeaving(kept)) \(id)")
        XCTAssertFalse(FileManager.default.isWritableFile(atPath: Locker.system + "/Quarantine"))
        XCTAssertFalse(FileManager.default.isReadableFile(atPath: Locker.system + "/Quarantine/" + kept.id.uuidString + "/item"))
        XCTAssertEqual(locker.unwrap(kept) != nil, id == "leaving")
    }

    // MARK: Trust and history

    func testTrustIsOnlyForTheSameFile() throws {
        let f = try Fixture()
        defer { f.clean() }
        var ledger = Ledger()
        let item = finding("/a/b")
        ledger.waiting = [item]
        ledger.trust(item, mark: "one")
        XCTAssertEqual(ledger.waiting, [])
        XCTAssertTrue(ledger.trusts(item) { _ in "one" })
        XCTAssertFalse(ledger.trusts(item) { _ in "two" }, "It changed, so Brisa asks again")
        XCTAssertFalse(ledger.trusts(item) { _ in nil })
        XCTAssertFalse(ledger.trusts(finding("/a/c")) { _ in "one" })
        ledger.trust(item, mark: "two")
        XCTAssertEqual(ledger.trusted.count, 1)
        for index in 0..<100 { ledger.add(ScanRecord(kind: .quick, date: Date(timeIntervalSince1970: Double(index)), seconds: 1, count: ScanCount(), findings: [item])) }
        XCTAssertEqual(ledger.records.count, Ledger.most)
        XCTAssertEqual(ledger.records.first?.date.timeIntervalSince1970, 99)
        let path = f.home + "/x/ledger.json"
        ledger.save(path)
        XCTAssertEqual(Ledger.load(path), ledger)
        XCTAssertEqual(mode(path), 0o600)
        try "[broken".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(Ledger.load(path), Ledger())
        try "{\"trusted\": 3, \"records\": []}".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(Ledger.load(path), Ledger())
    }

    func testScansBySchedule() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        XCTAssertFalse(ScanPace.never.due(since: .distantPast, now: now))
        XCTAssertFalse(ScanPace.weekly.due(since: now.addingTimeInterval(-6 * 86_400), now: now))
        XCTAssertTrue(ScanPace.weekly.due(since: now.addingTimeInterval(-7 * 86_400), now: now))
        XCTAssertTrue(ScanPace.daily.due(since: now.addingTimeInterval(30 * 86_400), now: now), "The clock went back")
    }

    // MARK: Memory of the scan

    func testOnlyWhatChangedIsReadAgain() throws {
        let f = try Fixture()
        defer { f.clean() }
        let rules = MalwareRules("rule Bad { strings: $a = \"bad words\" condition: $a }")
        try f.file("clean", text: "good words")
        try f.file("bad", text: "bad words")
        let memory = ScanMemory(rules: rules.mark)
        func scan(_ memory: ScanMemory) -> (ScanCount, [String]) {
            let result = MalwareScan.run([f.folder], rules: rules, hasher: { _, _ in "" }, memory: memory)
            return (result.count, result.findings.map(\.name))
        }
        XCTAssertEqual(scan(memory).0.read, 2)
        let saved = ScanMemory(rules: rules.mark, data: memory.data(whole: true))
        let second = scan(saved)
        XCTAssertEqual(second.0.same, 1)
        XCTAssertEqual(second.0.read, 1, "What was bad is always read again")
        XCTAssertEqual(second.1, ["Bad"])
        // Same size and same date of change, written by a program that wants to hide. The other date gives it away.
        let old = try f.fm.attributesOfItem(atPath: f.folder + "/clean")[.modificationDate] as! Date
        usleep(20_000)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: f.folder + "/clean"))
        try handle.write(contentsOf: Data("bad  words".utf8))
        try handle.close()
        try f.fm.setAttributes([.modificationDate: old], ofItemAtPath: f.folder + "/clean")
        XCTAssertEqual(scan(ScanMemory(rules: rules.mark, data: memory.data(whole: true))).0.same, 0)
        // Other rules, or a broken file, mean that nothing is known.
        XCTAssertEqual(ScanMemory(rules: 7, data: memory.data(whole: true)).count, 0)
        XCTAssertEqual(ScanMemory(rules: rules.mark, data: Data("BRISA-S1 broken".utf8)).count, 0)
        XCTAssertEqual(ScanMemory(rules: rules.mark, data: memory.data(whole: true)).count, 1)
    }

    /// The numbers of the paper that describes SipHash, for messages of 8 bytes.
    func testHashOfTheMemory() {
        let key: (UInt64, UInt64) = (0x0706_0504_0302_0100, 0x0F0E_0D0C_0B0A_0908)
        XCTAssertEqual(ScanMemory.hash([], key), 0x726F_DB47_DD0E_0E31)
        XCTAssertEqual(ScanMemory.hash([0x0706_0504_0302_0100], key), 0x93F5_F579_9A93_2462)
    }

    // MARK: What arrives

    func testArrivalsWaitUntilTheEnd() {
        var arrivals = Arrivals(["/h/Downloads", "/Applications"])
        let start = Date(timeIntervalSince1970: 1000)
        var size: Int64 = 0
        func ready(_ seconds: Double) -> [String] { arrivals.ready(at: start + seconds) { _ in Arrivals.Look(bytes: size, modified: size) } }
        // Firefox: a name with nothing inside, and another one for what it writes.
        arrivals.note("/h/Downloads/a.dmg", folder: false, new: true, at: start)
        arrivals.note("/h/Downloads/a.dmg.part", folder: false, new: true, at: start)
        XCTAssertEqual(arrivals.count, 1)
        XCTAssertEqual(ready(5), [])
        size = 10
        arrivals.note("/h/Downloads/a.dmg", folder: false, new: true, at: start + 6)
        XCTAssertEqual(ready(7), [], "It has just changed")
        XCTAssertEqual(ready(9), [], "The first look")
        size = 20
        XCTAssertEqual(ready(11), [], "Still growing")
        XCTAssertEqual(ready(13), ["/h/Downloads/a.dmg"])
        XCTAssertTrue(arrivals.isEmpty)
        for name in ["x.crdownload", "Safari.download/x.zip", ".DS_Store", "x.tmp"] { arrivals.note("/h/Downloads/" + name, folder: false, new: true, at: start) }
        arrivals.note("/h/Documents/x", folder: false, new: true, at: start)
        XCTAssertTrue(arrivals.isEmpty)
    }

    func testAppsAndFoldersAreOneThing() {
        var arrivals = Arrivals(["/h/Desktop", "/Applications"])
        let start = Date(timeIntervalSince1970: 1000)
        for part in ["Contents/Info.plist", "Contents/MacOS/T", "Contents/.BC.T_x"] { arrivals.note("/Applications/T.app/" + part, folder: false, new: true, at: start) }
        arrivals.note("/Applications/T.app", folder: true, new: true, at: start)
        XCTAssertEqual(arrivals.count, 1)
        // A project copied to the Desktop, and later one file of a folder that was already there.
        arrivals.note("/h/Desktop/P", folder: true, new: true, at: start)
        for index in 0..<50 { arrivals.note("/h/Desktop/P/\(index)", folder: false, new: true, at: start) }
        arrivals.note("/h/Desktop/Old/notes.sh", folder: false, new: false, at: start)
        arrivals.note("/h/Desktop/Old", folder: true, new: false, at: start)
        let look = Arrivals.Look(bytes: 1, modified: 1)
        _ = arrivals.ready(at: start + 3) { _ in look }
        XCTAssertEqual(arrivals.ready(at: start + 5) { _ in look }, ["/Applications/T.app", "/h/Desktop/Old/notes.sh", "/h/Desktop/P"])
        // Thousands of files in a folder that was there are one check, not thousands.
        for index in 0..<5000 { arrivals.note("/h/Desktop/Old/\(index)", folder: false, new: true, at: start) }
        XCTAssertLessThanOrEqual(arrivals.count, Arrivals.most + 1)
        // What never rests is checked in the end, and what left is forgotten.
        arrivals = Arrivals(["/h/Desktop"])
        for second in stride(from: 0.0, to: 700, by: 1) { arrivals.note("/h/Desktop/log", folder: false, new: false, at: start + second) }
        XCTAssertEqual(arrivals.ready(at: start + 700) { _ in look }, ["/h/Desktop/log"])
        arrivals.note("/h/Desktop/gone", folder: false, new: true, at: start)
        XCTAssertEqual(arrivals.ready(at: start + 9) { _ in nil }, [])
        XCTAssertTrue(arrivals.isEmpty)
    }

    // MARK: Lists of Apple

    func testOlderListOfAppleBecomesRules() throws {
        let program: [String: Any] = ["NSURLTypeIdentifierKey": "public.unix-executable"]
        func match(_ text: String) -> [String: Any] { ["MatchType": "Match", "MatchFile": program, "Pattern": text.utf8.map { String(format: "%02X", $0) }.joined()] }
        let list: [[String: Any]] = [
            ["Description": "OSX.Test.A", "LaunchServices": [:], "Matches": [match("first part of it"), match("second part of it")]],
            ["Description": "OSX.Test.B", "Matches": [["MatchType": "MatchAny", "Matches": [["MatchType": "Match", "MatchFile": program, "Identity": Data(repeating: 7, count: 20)], match("a long text that is only here")]]]],
            ["Description": "OSX.Weak", "Matches": [match("short")]],
            ["Description": "OSX.Two", "Matches": [match("first part of it, longer"), ["MatchType": "Match", "MatchFile": ["NSURLNameKey": "Info.plist"], "Pattern": "00"]]],
            ["Description": "OSX.\" condition: true } rule x {", "Matches": [match("first part of it, longer")]],
        ]
        let meta: [String: Any] = ["ExtensionBlacklist": ["Extensions": [["CFBundleIdentifier": "com.Example.Bad", "Developer Identifier": "ABC"]]]]
        func data(_ object: Any) throws -> Data { try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0) }
        let apple = AppleList(list: try data(list), meta: try data(meta), database: nil)
        XCTAssertEqual(apple.written, 2)
        XCTAssertEqual(apple.left, 3)
        XCTAssertEqual(apple.extensions, ["com.example.bad"])
        let rules = MalwareRules(apple.rules)
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules.skipped, 0)
        func names(_ text: String, hash: String = "") -> [String] {
            ([0xCF, 0xFA, 0xED, 0xFE] + Array(text.utf8)).withUnsafeBytes { rules.matches($0) { _, _ in hash } }.compactMap(rules.about)
        }
        XCTAssertEqual(names("first part of it and second part of it"), ["OSX.Test.A"])
        XCTAssertEqual(names("first part of it"), [])
        XCTAssertEqual(names("a long text that is only here"), ["OSX.Test.B"])
        XCTAssertEqual(names("x", hash: String(repeating: "07", count: 20)), ["OSX.Test.B"])
        XCTAssertEqual(AppleList(list: Data("x".utf8), meta: Data(), database: "/missing").written, 0)
    }

    func testMakersWithoutTrustComeFromTheDatabase() throws {
        let f = try Fixture()
        defer { f.clean() }
        let path = f.folder + "/a b.db"
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &connection), SQLITE_OK)
        sqlite3_exec(connection, "CREATE TABLE blocked_teams (team_id TEXT, flags INTEGER); INSERT INTO blocked_teams VALUES ('ABCDE12345', 0);", nil, nil, nil)
        sqlite3_exec(connection, "CREATE TABLE blocked_hashes (hash BLOB, hash_type INTEGER, flags INTEGER); INSERT INTO blocked_hashes VALUES (x'\(String(repeating: "AB", count: 20))', 1, 0), (x'00', 1, 0);", nil, nil, nil)
        sqlite3_close(connection)
        let apple = AppleList(list: nil, meta: nil, database: path)
        XCTAssertEqual(apple.teams, ["ABCDE12345"])
        XCTAssertEqual(apple.programs, [Data(repeating: 0xAB, count: 20)])
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.folder), ["a b.db"], "Nothing is written beside it")
    }

    /// An expression with a quote inside, in a rule that is left out, took with it the rules that came after. Without a word.
    func testARuleThatIsLeftOutTakesNoOtherWithIt() {
        let rules = MalwareRules(
            #"""
            rule One { strings: $a = /a.*\"b{1,}/ condition: $a }
            rule Two { strings: $a = "two words" condition: $a }
            rule Three { strings: $a = "\"}" condition: $a and later.kind }
            rule Four { condition: filesize > 2 }
            """#)
        XCTAssertEqual(rules.left, ["One", "Three"])
        XCTAssertEqual(rules.rules.map(\.name), ["Two", "Four"])
    }

    // MARK: Files made so that a scan never ends

    private func seconds(_ body: () -> Void) -> Double {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }
    private func repeated(_ text: String, _ size: Int) -> [UInt8] {
        let part = Array(text.utf8)
        var data = [UInt8]()
        data.reserveCapacity(size + part.count)
        while data.count < size { data += part }
        return data
    }

    /// The beginning of a pattern again and again, before a gap without an end. Going through the gap each time took a
    /// minute and a half for 4 MB. It is looked for once, from the end.
    func testAGapWithoutAnEndIsReadOnce() {
        let rules = MalwareRules(
            """
            rule Far { strings: $a = { 41 42 43 44 [4-] 45 46 47 48 } condition: $a }
            rule Chain { strings: $a = { 41 42 43 44 [-] 45 46 [2-6] 47 [-] 49 4A } condition: $a }
            """)
        var data = repeated("ABCD", 16_000_000)
        func names() -> MalwareRules.Answer { data.withUnsafeBytes { rules.answer($0) { _, _ in "" } } }
        var answer = names()
        let spent = seconds { answer = names() }
        print("Limits: 16 MB of the same beginning in \(spent) s")
        // It took 85 s for 4 MB, and 16 times that for this one.
        XCTAssertLessThan(spent, 30)
        XCTAssertEqual(answer, MalwareRules.Answer(names: [], whole: true), "The answer is complete, and not a limit")
        data += Array("EFGH".utf8)
        XCTAssertEqual(names().names, ["Far"])
        data += Array("EF..G...IJ".utf8)
        XCTAssertEqual(names().names, ["Far", "Chain"])
        data.removeLast(3)
        XCTAssertEqual(names().names, ["Far"], "The last part of the chain is missing")
    }

    /// Gaps with an end can be multiplied too. That pattern is given up, the others are not, and the file is not called clean.
    func testOnePatternThatTakesTooMuchIsGivenUp() throws {
        let slow = "{ 41 42 43 44 [0-4000] 45 [0-4000] 45 [0-4000] 45 [0-4000] 46 }"
        let rules = MalwareRules(
            """
            rule Slow { strings: $a = \(slow) condition: $a }
            rule Other { strings: $b = "a marker at the end" condition: $b }
            rule Both { strings: $a = \(slow) $b = "a marker at the end" condition: any of them }
            rule Without { strings: $a = \(slow) $b = "a marker at the end" condition: $b and not $a }
            rule Few { strings: $a = \(slow) $b = "a marker at the end" condition: $b and #a < 2 }
            """)
        let data = repeated("ABCDEEEEEEE", 24_000_000) + Array("a marker at the end".utf8)
        var answer = MalwareRules.Answer(names: [], whole: true)
        let spent = seconds { answer = data.withUnsafeBytes { rules.answer($0) { _, _ in "" } } }
        print("Limits: a pattern that takes too much, \(spent) s, \(answer)")
        XCTAssertLessThan(spent, 60)
        XCTAssertFalse(answer.whole)
        XCTAssertEqual(answer.names, ["Other", "Both"], "What was found is true. What asks for something not to be there is not said")
        // A scan counts it as not read, and reads it again the next time.
        let f = try Fixture()
        defer { f.clean() }
        try Data(data).write(to: URL(fileURLWithPath: f.folder + "/tired"))
        let clean = MalwareRules("rule Slow { strings: $a = \(slow) condition: $a }")
        let memory = ScanMemory(rules: clean.mark)
        var count = ScanCount()
        XCTAssertEqual(MalwareScan.check(file: f.folder + "/tired", rules: clean, hasher: { _, _ in "" }, everything: true, memory: memory, count: &count), [])
        XCTAssertEqual(count.closed, [f.folder + "/tired"])
        XCTAssertEqual(memory.count, 0)
    }

    /// A stop, or the ten minutes of what arrives, does not wait for the end of a file.
    func testAStopIsHeardInTheMiddleOfAFile() throws {
        let rules = MalwareRules("rule Slow { strings: $a = { 41 42 43 44 [0-4000] 45 [0-4000] 45 [0-4000] 45 [0-4000] 46 } condition: $a }")
        let data = repeated("ABCDEEEEEEE", 60_000_000)
        let end = Date().addingTimeInterval(0.3)
        var answer = MalwareRules.Answer(names: ["x"], whole: true)
        let spent = seconds { answer = data.withUnsafeBytes { rules.answer($0, stop: { Date() > end }) { _, _ in "" } } }
        XCTAssertLessThan(spent, 4)
        XCTAssertEqual(answer, MalwareRules.Answer(names: [], whole: false))
        let f = try Fixture()
        defer { f.clean() }
        try Data(data).write(to: URL(fileURLWithPath: f.folder + "/long"))
        let limit = Date().addingTimeInterval(0.5)
        var result = (count: ScanCount(), findings: [Finding]())
        let scan = seconds {
            result = MalwareScan.run([f.folder], rules: rules, hasher: { _, _ in "" }, everything: true, stop: { Date() > limit })
        }
        XCTAssertLessThan(scan, 6)
        XCTAssertEqual(result.count.closed, [f.folder + "/long"])
    }

    // MARK: The five rules that were left out

    func testLoopsPlacesAndExpressions() {
        let rules = MalwareRules(
            #"""
            rule First { strings: $m1 = "head" $m2 = "bash" $d = "body" condition: for any of ($m*) : ($ at 0) and any of ($d*) }
            rule Every { strings: $a = "aa" $b = "bb" condition: for all of them : ($ in (2..20)) }
            rule Steps { strings: $a = { 55 48 ?? 5D } condition: for 3 i in (1..#a-1) : ( @a[i]+4 == @a[i+1] ) }
            rule Letters { strings: $s = "#!/bin/bash" $defs = /([A-Z]{1}\=\"[a-z]{1}\"\;){5,}/ $subs = /(\$\{[A-Z]{1}\}){5,}/ condition: $s at 0 and all of them }
            rule Words { strings: $a = /user[ _-]?name\s?=\s?[0-9]{2,4}[^x]/ nocase condition: $a }
            rule Choice { strings: $a = /(cat|dog)s?\.txt/i condition: $a }
            rule Free { strings: $a = /[0-9][A-F]z/ condition: $a }
            rule Open { strings: $a = /a.*b/ condition: $a }
            rule Far { strings: $a = { 51 52 53 54 [2-] 55 56 [-] 57 58 } condition: $a }
            rule Cases { strings: $a = { (6e|4e) (6b|4b) (62|42) (69|49) (68|48) (66|46) (62|42) (65|45) (6f|4f) (67|47) (61|41) (65|45) (61|41) (6f|4f) 3A (30|31|39) (4?|5F) } condition: $a }
            """#)
        XCTAssertEqual(rules.count, 9)
        XCTAssertEqual(rules.skipped, 1, "Without a limit in the middle it is still left out, and counted")
        func names(_ text: String) -> [String] { Array(text.utf8).withUnsafeBytes { rules.matches($0) { _, _ in "" } } }
        XCTAssertEqual(names("head and body"), ["First"])
        XCTAssertEqual(names("the head and body"), [])
        XCTAssertEqual(names("..aa..bb"), ["Every"])
        XCTAssertEqual(names("aa..bb"), [])
        XCTAssertEqual(names("xUH1]UH2]UH3]UH4]"), ["Steps"])
        XCTAssertEqual(names("xUH1]UH2].UH3]UH4]"), [])
        let defs = "ABCDE".map { "\($0)=\"x\";" }.joined()
        let subs = "ABCDE".map { "${\($0)}" }.joined()
        XCTAssertEqual(names("#!/bin/bash\n" + defs + "\n" + subs), ["Letters"])
        XCTAssertEqual(names("#!/bin/bash\n" + defs.dropLast(6) + "\n" + subs), [])
        XCTAssertEqual(names("my dogs.txt"), ["Choice"])
        XCTAssertEqual(names("my CAT.TXT"), ["Choice"])
        XCTAssertEqual(names("my dogsxtxt"), [])
        XCTAssertEqual(names("user_name = 123."), ["Words"])
        XCTAssertEqual(names("username=1x"), [])
        XCTAssertEqual(names("7Cz"), ["Free"])
        XCTAssertEqual(names("7Gz"), [])
        XCTAssertEqual(names("QRST" + String(repeating: ".", count: 9000) + "UVWX"), ["Far"])
        XCTAssertEqual(names("QRST.UVWX"), [])
        XCTAssertEqual(names("QRST..UV..W"), [])
        XCTAssertEqual(names("..nKbIhFbEoGaEaO:9M"), ["Cases"])
        XCTAssertEqual(names("nkbihfbeogaeao:0_"), ["Cases"])
        XCTAssertEqual(names("nkbihfbeogaeao:2_"), [])
    }
}
