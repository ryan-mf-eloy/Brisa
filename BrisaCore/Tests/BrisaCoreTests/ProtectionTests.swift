import CSQLite
import XCTest

@testable import BrisaCore

/// The quarantine, what the person trusts, the memory of the scan, what arrives and the lists of Apple. Only files made here.
final class ProtectionTests: XCTestCase {
    private let empty = MalwareRules("")
    private func finding(_ path: String) -> Finding { Finding(path: path, name: "Test", level: .malware, reason: "x", harm: .sample) }
    private func mode(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1 }

    // MARK: Quarantine

    func testQuarantineTakesTheWayToRunAndGivesEverythingBack() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = Locker(f.home + "/quarantine")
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
        let locker = Locker(f.home + "/quarantine")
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

    /// The scripts that run with the password of the administrator, tried here with a shell and without it.
    func testScriptsOfTheAdministratorMoveOnlyWhatTheySay() throws {
        let f = try Fixture()
        defer { f.clean() }
        let locker = Locker(f.home + "/quarantine")
        let path = f.folder + "/it's; touch oops $(touch oops).plist"
        try "x".write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o644)
        let kept = try locker.prepare(path, finding(path))
        try locker.admit(kept)
        func run(_ script: String) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            process.currentDirectoryURL = URL(fileURLWithPath: f.folder)
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        XCTAssertEqual(try run(locker.script(takes: kept)), 0)
        XCTAssertEqual(mode(locker.place(kept)), 0)
        XCTAssertFalse(f.fm.fileExists(atPath: path))
        try "other".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertNotEqual(try run(locker.script(restores: kept)), 0, "Never on top of something else")
        try f.fm.removeItem(atPath: path)
        XCTAssertEqual(try run(locker.script(restores: kept)), 0)
        XCTAssertEqual(mode(path), 0o644)
        XCTAssertFalse(f.fm.fileExists(atPath: f.folder + "/oops"))
        if let folder = ProcessInfo.processInfo.environment["BRISA_SCRIPTS"] {
            // For the machine of the validation, which runs them with the real folder of the Mac.
            let daemon = Kept(
                id: UUID(), original: "/Library/LaunchDaemons/org.brisa.test.plist", finding: finding("x"), date: Date(), bytes: 1, folder: false, mode: 0o644,
                elevated: true, origin: [])
            let real = Locker(folder + "/quarantine")
            try real.admit(daemon)
            try real.script(takes: daemon).write(toFile: folder + "/take.sh", atomically: true, encoding: .utf8)
            try real.script(restores: daemon).write(toFile: folder + "/restore.sh", atomically: true, encoding: .utf8)
        }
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
