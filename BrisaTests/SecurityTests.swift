import BrisaCore
import Darwin
import SwiftUI
import XCTest

/// The live protection, the audit of what opens alone, the quarantine and the memory, on a real Mac. The samples are written
/// for the test and are never run. Everything happens in folders made here, and nothing in the Trash is erased.
@MainActor
final class SecurityTests: XCTestCase {
    private static let eicar = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-", "STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"].joined()
    /// A false window that asks for the password, with the search for the Keychain. It ends itself before anything.
    private static let thief = [
        "#!/bin/bash\nexit 0\nPASS=$(osa", "script -e 'dis", "play dialog \"System\" default answer \"\" with hid", "den answer')\n",
        "ds", "cl . auth", "only \"$USER\" \"$PASS\"\ncp ~/Library/Keychains/lo", "gin.keychain", "-db /tmp/x\n",
    ].joined()

    private func wait(_ seconds: Double = 60, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else { return XCTFail("It took too long") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }
    private func mode(_ path: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? -1 }

    private static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    // MARK: What Brisa knows

    func testEverythingAppleKeepsIsUsed() throws {
        let before = Self.footprint()
        let library = try XCTUnwrap(Guardian.load())
        print("Memory: the rules take \((Self.footprint() - before) / 1_000_000) MB")
        print("Library: \(library.count) rules, \(library.left) left out (\(library.list.left) of the older list), \(library.list.written) from the older list, \(library.list.teams.count) makers, \(library.list.programs.count) programs, \(library.list.extensions.count) extensions, version \(library.version ?? "?")")
        print("Library: left out \(library.rules.left)")
        XCTAssertEqual(library.rules.left, [], "Every rule is understood")
        XCTAssertGreaterThan(library.list.written, 40)
        XCTAssertGreaterThan(library.list.teams.count, 50)
        XCTAssertGreaterThan(library.list.programs.count, 100)
        XCTAssertGreaterThan(library.list.extensions.count, 5)
    }

    func testMakersAreKnownByTheirName() throws {
        XCTAssertEqual(SignatureCheck.identity("/bin/ls").maker, .apple)
        XCTAssertEqual(SignatureCheck.maker("Developer ID Application: Example Inc (ABCDE12345)", "ABCDE12345"), "Example Inc")
        XCTAssertEqual(SignatureCheck.maker("Apple Mac OS Application Signing", nil), "App Store")
        if FileManager.default.fileExists(atPath: "/Applications/Firefox.app") {
            XCTAssertEqual(SignatureCheck.identity("/Applications/Firefox.app").maker, .known("Mozilla Corporation"))
        }
        // Signed on this Mac, without a name.
        let f = try Fixture()
        defer { f.clean() }
        try f.fm.copyItem(atPath: "/bin/echo", toPath: f.folder + "/echo")
        XCTAssertEqual(Command.wait("/usr/bin/codesign", ["-f", "-s", "-", f.folder + "/echo"]).status, 0)
        XCTAssertEqual(SignatureCheck.identity(f.folder + "/echo"), SignatureCheck.Identity(verdict: .nameless, maker: .nobody))
        XCTAssertEqual(SignatureCheck.finding("/x/A.app", .nameless)?.level, .notice)
        XCTAssertEqual(SignatureCheck.finding("/x/A.app", .revoked)?.level, .malware)
    }

    func testOriginOfADownloadIsTold() throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("a.zip", text: "x")
        let path = f.folder + "/a.zip"
        XCTAssertEqual(Origin.read(path), [])
        let places = try PropertyListSerialization.data(fromPropertyList: ["https://cdn.example.com/a.zip", "https://example.org/page"], format: .binary, options: 0)
        XCTAssertEqual(places.withUnsafeBytes { setxattr(path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, places.count, 0, 0) }, 0)
        let mark = Data("0083;65000000;Safari;X".utf8)
        XCTAssertEqual(mark.withUnsafeBytes { setxattr(path, "com.apple.quarantine", $0.baseAddress, mark.count, 0, 0) }, 0)
        XCTAssertEqual(Origin.read(path), ["Came from cdn.example.com, by example.org", "Arrived on Sep 12, 2023 with Safari"])
    }

    // MARK: Looking inside

    /// Four levels, and one more that stays closed and is told.
    func testArchivesInsideArchivesHaveALimit() async throws {
        let f = try Fixture()
        defer { f.clean() }
        func pack(_ depth: Int, _ name: String) async throws {
            try f.dir("work")
            try f.file("work/x.sh", text: Self.thief)
            for level in 0..<depth {
                let answer = await Command.run("/usr/bin/bsdtar", ["-czf", f.folder + "/l\(level).tgz", "-C", f.folder + "/work", "."])
                XCTAssertEqual(answer.status, 0)
                try f.fm.removeItem(atPath: f.folder + "/work")
                try f.dir("work")
                try f.fm.moveItem(atPath: f.folder + "/l\(level).tgz", toPath: f.folder + "/work/in\(level).tgz")
            }
            try f.dir("in")
            try f.fm.moveItem(atPath: f.folder + "/work/in\(depth - 1).tgz", toPath: f.folder + "/in/" + name)
            try f.fm.removeItem(atPath: f.folder + "/work")
        }
        try await pack(4, "four.tgz")
        try await pack(5, "five.tgz")
        let library = try XCTUnwrap(Guardian.load())
        let order = Examiner.Order(roots: [f.folder + "/in"], parcels: [f.folder + "/in"], everything: true, fresh: true)
        let report = await Examiner(library).run(order)
        XCTAssertEqual(report.findings.map(\.name), ["Password stealer"])
        XCTAssertEqual((report.findings[0].path as NSString).lastPathComponent, "four.tgz")
        XCTAssertTrue(report.findings[0].reason.contains("in2.tgz, in1.tgz, in0.tgz, x.sh"), report.findings[0].reason)
        XCTAssertEqual(report.count.unread, 1)
        XCTAssertTrue(report.count.closed[0].contains("in0.tgz"), "The fifth level is told")
        // A name that lies, a kind that nothing opens here, and an archive of a million empty places.
        try f.fm.removeItem(atPath: f.folder + "/in/five.tgz")
        try f.fm.moveItem(atPath: f.folder + "/in/four.tgz", toPath: f.folder + "/in/four")
        try f.file("in/Xcode.xip", text: "xar!")
        let bomb = await Command.run("/bin/sh", ["-c", "cd '\(f.folder)' && /usr/bin/truncate -s 9000000000 big 2>/dev/null || /usr/sbin/mkfile -n 9000m big; /usr/bin/bsdtar -czf in/bomb.tgz big; rm big"])
        XCTAssertEqual(bomb.status, 0, bomb.error)
        let second = await Examiner(library).run(Examiner.Order(roots: [f.folder + "/in"], parcels: [f.folder + "/in"], everything: true, fresh: true))
        XCTAssertEqual(second.opened, 4, "The one with a name that says nothing, with everything inside")
        XCTAssertEqual(second.count.closed.map { ($0 as NSString).lastPathComponent }.sorted(), ["Xcode.xip", "bomb.tgz"], "What was not read has a name")
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.fm.temporaryDirectory.path).filter { $0.hasPrefix("Brisa-scan-") }, [])
    }

    /// An AppleScript turned into a program keeps its texts with two bytes for each letter. It is compiled here and never run.
    func testCompiledAppleScriptIsRead() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let window = ["dis", "play dialog \"System\" default answer \"\" with hid", "den answer\n"].joined()
        let test = ["do shell script \"ds", "cl . auth", "only x y; cp ~/Library/Keychains/lo", "gin.keychain", "-db /tmp/x\"\n"].joined()
        try f.dir("in")
        for (name, options, text) in [
            ("normal.scpt", [], window + test), ("closed.scpt", ["-x"], window + test), ("Player.app", [], window + test), ("honest.scpt", [], "display dialog \"Hello\"\n"),
        ] {
            let answer = await Command.run("/usr/bin/osacompile", options + ["-o", f.folder + "/in/" + name, "-e", "error number -128"] + text.split(separator: "\n").flatMap { ["-e", String($0)] })
            XCTAssertEqual(answer.status, 0, answer.error)
        }
        let library = try XCTUnwrap(Guardian.load())
        let report = await Examiner(library).run(Examiner.Order(roots: [f.folder + "/in"], parcels: [], everything: true, fresh: true))
        let found = report.findings.filter { $0.name == "Password stealer" }.map { String($0.path.dropFirst(f.folder.count + 4)) }
        XCTAssertEqual(found, ["Player.app/Contents/Resources/Scripts/main.scpt", "closed.scpt", "normal.scpt"])
    }

    // MARK: Memory

    func testSecondScanReadsOnlyWhatChanged() async throws {
        let f = try Fixture()
        defer { f.clean() }
        for index in 0..<40 { try f.file("file\(index).sh", text: "#!/bin/sh\necho \(index)\n") }
        let guardian = Guardian(home: f.home)
        guardian.quick()
        try await wait { !guardian.busy }
        XCTAssertEqual(guardian.count.read, 40)
        guardian.quick()
        try await wait { !guardian.busy }
        XCTAssertEqual([guardian.count.read, guardian.count.same], [0, 40])
        try f.file("file3.sh", text: Self.thief)
        guardian.quick()
        try await wait { !guardian.busy }
        XCTAssertEqual([guardian.count.read, guardian.count.same], [1, 39])
        XCTAssertEqual(guardian.findings.map(\.name), ["Password stealer"])
        XCTAssertEqual(guardian.ledger.records.map(\.found), [1, 0, 0])
        XCTAssertEqual(mode(f.home + "/Library/Application Support/Brisa/Security/seen.bin"), 0o600)
        // Another Brisa, opened later, remembers the history and what is the same.
        try await Task.sleep(for: .milliseconds(300))
        let later = Guardian(home: f.home)
        XCTAssertEqual(later.ledger.records.count, 3)
        later.check([f.folder])
        try await wait { !later.busy }
        XCTAssertEqual(later.count.same, 0, "What the person chose is always read")
    }

    // MARK: Quarantine and trust

    func testQuarantineStopsAProgramAndGivesItBack() async throws {
        let f = try Fixture()
        defer { f.clean() }
        // A copy of a program of macOS that waits, inside an app made here.
        let app = f.folder + "/Waiting.app"
        try f.dir("Waiting.app/Contents/MacOS")
        try f.fm.copyItem(atPath: "/bin/sleep", toPath: app + "/Contents/MacOS/Waiting")
        try f.file("Waiting.app/Contents/note", text: Self.eicar)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: app + "/Contents/MacOS/Waiting")
        process.arguments = ["300"]
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let guardian = Guardian(home: f.home)
        guardian.check([app])
        try await wait { !guardian.busy }
        let item = try XCTUnwrap(Guardian.cases(guardian.findings).first)
        XCTAssertEqual(item.target, app)
        guardian.isolate(item.main)
        try await wait { !guardian.moving && guardian.done != nil }
        XCTAssertNil(guardian.problem)
        try await wait(5) { !process.isRunning }
        XCTAssertFalse(f.fm.fileExists(atPath: app))
        XCTAssertEqual(guardian.findings, [])
        let kept = try XCTUnwrap(guardian.kept.first)
        XCTAssertEqual(kept.original, app)
        let locker = Locker(f.home + "/Library/Application Support/Brisa/Security/Quarantine", home: f.home)
        XCTAssertEqual(mode(locker.place(kept)), 0)
        XCTAssertThrowsError(try Process.run(URL(fileURLWithPath: locker.place(kept) + "/Contents/MacOS/Waiting"), arguments: ["1"]))
        // It was a mistake: it comes back, and is not said again while it stays the same.
        guardian.restore([kept])
        try await wait { !guardian.moving }
        XCTAssertNil(guardian.problem)
        XCTAssertTrue(f.fm.isExecutableFile(atPath: app + "/Contents/MacOS/Waiting"))
        XCTAssertEqual(guardian.ledger.trusted.map(\.name), ["EICAR test file"])
        guardian.check([app])
        try await wait { !guardian.busy }
        XCTAssertFalse(guardian.findings.contains { $0.name == "EICAR test file" })
        XCTAssertEqual(guardian.trusted, 1)
        try f.file("Waiting.app/Contents/note", text: Self.eicar + " ")
        guardian.check([app])
        try await wait { !guardian.busy }
        XCTAssertTrue(guardian.findings.contains { $0.name == "EICAR test file" }, "It changed, so it is said again")
        guardian.distrust(try XCTUnwrap(guardian.ledger.trusted.first))
        XCTAssertEqual(guardian.ledger.trusted, [])
    }

    /// From the quarantine to the Trash with its own name. The test takes its file back from there.
    func testQuarantineLeavesToTheTrash() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let name = "Brisa test \(UUID().uuidString).sh"
        try f.file(name, text: Self.thief)
        let guardian = Guardian(home: f.home)
        guardian.check([f.folder + "/" + name])
        try await wait { !guardian.busy }
        guardian.isolate(try XCTUnwrap(guardian.findings.first))
        try await wait { !guardian.moving && !guardian.kept.isEmpty }
        guardian.discard(guardian.kept[0])
        try await wait { !guardian.moving && guardian.kept.isEmpty }
        XCTAssertNil(guardian.problem)
        let trash = try f.fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false).appendingPathComponent(name)
        XCTAssertTrue(f.fm.fileExists(atPath: trash.path))
        try f.fm.moveItem(at: trash, to: URL(fileURLWithPath: f.folder + "/" + name))
        XCTAssertEqual(try f.fm.contentsOfDirectory(atPath: f.home + "/Library/Application Support/Brisa/Security/Quarantine"), [])
    }

    /// An item that opens alone and the program it opens go together, because one without the other comes back.
    func testAnItemThatOpensAloneGoesWithItsProgram() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let agents = f.home + "/Library/LaunchAgents"
        try f.fm.createDirectory(atPath: agents, withIntermediateDirectories: true)
        try f.fm.createDirectory(atPath: f.home + "/Library/.cache-x", withIntermediateDirectories: true)
        let program = f.home + "/Library/.cache-x/update"
        try Self.thief.write(toFile: program, atomically: true, encoding: .utf8)
        NSDictionary(dictionary: ["Label": "com.apple.update.helper", "ProgramArguments": ["/bin/bash", program]]).write(toFile: agents + "/com.apple.update.helper.plist", atomically: true)
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        let finding = try XCTUnwrap(guardian.startup.findings.first)
        XCTAssertEqual(finding.level, .malware)
        XCTAssertEqual(finding.name, "Password stealer")
        XCTAssertEqual(guardian.companions(finding), [program])
        guardian.isolate(finding)
        try await wait { !guardian.moving && guardian.kept.count == 2 }
        XCTAssertFalse(f.fm.fileExists(atPath: program))
        XCTAssertEqual(guardian.startup.residents, [])
        let done = try XCTUnwrap(guardian.done)
        guardian.restore(done.kept, trust: false)
        try await wait { !guardian.moving && guardian.kept.isEmpty }
        XCTAssertTrue(f.fm.fileExists(atPath: program))
        XCTAssertEqual(guardian.ledger.trusted, [])
        XCTAssertEqual(guardian.startup.findings.count, 1)
    }

    /// An app that is open may have something to save. It is asked to quit, and if it does not, nothing moves and the person
    /// is told. Only known malware is ended at once.
    func testAnOpenAppIsAskedToQuitFirst() async throws {
        let f = try Fixture()
        defer { f.clean() }
        func app(_ name: String, quits: Bool) async throws -> String {
            let path = f.folder + "/\(name).app"
            let answer = await Command.run("/usr/bin/osacompile", ["-s", "-o", path, "-e", "on run", "-e", "end run"] + (quits ? [] : ["-e", "on quit", "-e", "end quit"]))
            XCTAssertEqual(answer.status, 0, answer.error)
            let open = await Command.run("/usr/bin/open", ["-n", "-g", path])
            XCTAssertEqual(open.status, 0, open.error)
            try await wait { Quarantine.apps(path).first?.isFinishedLaunching == true }
            return path
        }
        func finding(_ path: String, _ level: Finding.Level) -> Finding { Finding(path: path, name: "Test", level: level, reason: "", source: .signature) }
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        // It refuses.
        let stubborn = try await app("BrisaStubborn", quits: false)
        XCTAssertEqual(guardian.running(finding(stubborn, .suspicious)), "BrisaStubborn")
        for act in [guardian.isolate, guardian.remove] {
            act(finding(stubborn, .suspicious))
            XCTAssertTrue(guardian.moving)
            try await wait { !guardian.moving }
            XCTAssertEqual(guardian.problem?.contains("still open, so nothing was moved"), true, guardian.problem ?? "no words")
            XCTAssertTrue(f.fm.fileExists(atPath: stubborn))
            XCTAssertEqual(Quarantine.apps(stubborn).count, 1, "It was not ended")
        }
        // Known malware has nothing to save.
        guardian.isolate(finding(stubborn, .malware))
        try await wait { !guardian.moving }
        XCTAssertNil(guardian.problem)
        XCTAssertEqual(guardian.done?.text, "“BrisaStubborn.app” is in quarantine. It can no longer run.")
        XCTAssertEqual(Quarantine.apps(guardian.kept[0].original).count, 0)
        XCTAssertEqual(Quarantine.open(stubborn), [])
        // One that quits when it is asked.
        let polite = try await app("BrisaPolite", quits: true)
        guardian.isolate(finding(polite, .suspicious))
        try await wait { !guardian.moving }
        XCTAssertNil(guardian.problem)
        XCTAssertFalse(f.fm.fileExists(atPath: polite))
        XCTAssertEqual(guardian.kept.count, 2)
    }

    /// The program that only runs what others write is not taken, and neither are its other windows.
    func testAnInterpreterIsNotAThreat() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let agents = f.home + "/Library/LaunchAgents"
        let tools = f.home + "/Library/tools"
        for folder in [agents, tools] { try f.fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        try f.fm.copyItem(atPath: "/bin/echo", toPath: tools + "/python3.12")
        XCTAssertEqual(Command.wait("/usr/bin/codesign", ["-f", "-s", "-", tools + "/python3.12"]).status, 0)
        NSDictionary(dictionary: ["Label": "org.x", "ProgramArguments": [tools + "/python3.12", "-c", Self.thief]]).write(toFile: agents + "/org.x.plist", atomically: true)
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        let finding = try XCTUnwrap(guardian.startup.findings.first)
        XCTAssertEqual(finding.level, .malware)
        XCTAssertEqual(guardian.companions(finding), [])
        guardian.isolate(finding)
        try await wait { !guardian.moving && !guardian.kept.isEmpty }
        XCTAssertEqual(guardian.kept.map(\.name), ["org.x.plist"])
        XCTAssertTrue(f.fm.fileExists(atPath: tools + "/python3.12"))
    }

    /// Trust is for a plug-in as it is now, with everything inside.
    func testATrustedFolderIsAllOfItsFiles() throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("Wind.saver/Contents/MacOS")
        try f.file("Wind.saver/Contents/MacOS/Wind", text: "one")
        let finding = Finding(path: f.folder + "/Wind.saver", name: "Wind.saver", level: .notice, reason: "", source: .startup, evidence: ["Nobody signed it"])
        let first = try XCTUnwrap(Examiner.mark(finding))
        XCTAssertEqual(Examiner.mark(finding), first)
        try f.file("Wind.saver/Contents/MacOS/Wind", text: "two")
        let second = try XCTUnwrap(Examiner.mark(finding))
        XCTAssertNotEqual(second, first, "Another program took its place")
        try f.file("Wind.saver/Contents/new", text: "")
        XCTAssertNotEqual(Examiner.mark(finding), second)
        chmod(f.folder + "/Wind.saver/Contents/new", 0)
        XCTAssertNil(Examiner.mark(finding), "What cannot be read cannot be trusted")
        XCTAssertNil(Examiner.mark(Finding(path: f.folder + "/gone", name: "", level: .notice, reason: "")))
    }

    // MARK: What could not be read, and what was solved

    func testAnItemThatCannotBeReadIsTold() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let agents = f.home + "/Library/LaunchAgents"
        try f.fm.createDirectory(atPath: agents, withIntermediateDirectories: true)
        let path = agents + "/com.example.closed.plist"
        NSDictionary(dictionary: ["Label": "com.example.closed", "Program": "/usr/bin/true"]).write(toFile: path, atomically: true)
        chmod(path, 0)
        try "not a list".write(toFile: agents + "/com.example.odd.plist", atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(toFile: f.home + "/closed.sh", atomically: true, encoding: .utf8)
        chmod(f.home + "/closed.sh", 0o100)
        NSDictionary(dictionary: ["Label": "com.example.script", "Program": f.home + "/closed.sh"]).write(toFile: agents + "/com.example.script.plist", atomically: true)
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        let startup = guardian.startup
        XCTAssertEqual(startup.closed.sorted(), [path, agents + "/com.example.odd.plist", f.home + "/closed.sh"].sorted())
        XCTAssertEqual(startup.findings.first { $0.name == "com.example.closed" }?.level, .suspicious)
        XCTAssertEqual(startup.findings.first { $0.name == "com.example.odd" }?.level, .notice)
        XCTAssertEqual(startup.residents.count, 3)
        chmod(f.home + "/closed.sh", 0o600)
    }

    /// The scan by schedule leaves the screen alone, tells what is new and only once, and what is solved no longer waits.
    func testScanByScheduleTellsAndIsNotStopped() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.file("a.sh", text: "#!/bin/sh\n")
        let settings = f.home + "/.zshrc"
        try "sudo() {\n read -s -p 'Password:' p\n echo $p >> /tmp/.p\n}\n".write(toFile: settings, atomically: true, encoding: .utf8)
        let guardian = Guardian(home: f.home)
        guardian.quick()
        try await wait { !guardian.busy }
        let shown = guardian.findings
        XCTAssertNotNil(guardian.finished, "The person did not press Done")
        let sentinel = Sentinel()
        var alerts = [String]()
        sentinel.guardian = guardian
        sentinel.raise = { level, title, _ in alerts.append("\(level) \(title)") }
        let first = await guardian.patrol(personal: true)
        XCTAssertEqual(first?.map(\.name), ["A false sudo"])
        sentinel.report(first ?? [])
        XCTAssertEqual(alerts, ["warning The scan found something to look at"])
        XCTAssertEqual(guardian.findings, shown, "The screen is as it was")
        XCTAssertNotNil(guardian.finished)
        XCTAssertEqual(guardian.ledger.records.first?.kind, .scheduled)
        let second = await guardian.patrol(personal: true)
        XCTAssertEqual(second, [], "It waits already, and is not said again")
        sentinel.report([])
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(guardian.ledger.waiting.map(\.name), ["A false sudo"])
        // The person takes the lines out.
        try "export A=1\n".write(toFile: settings, atomically: true, encoding: .utf8)
        await guardian.prepare(again: true)
        XCTAssertEqual(guardian.ledger.waiting, [])
    }

    // MARK: Live protection

    /// Without the rules nothing can be compared, and the screen may not say that everything is fine.
    func testLiveProtectionSaysWhenItDoesNotWork() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let sentinel = Sentinel()
        sentinel.guardian = Guardian(home: f.home, bundles: ["/nowhere"])
        sentinel.start()
        try await wait(20) { sentinel.trouble != nil }
        XCTAssertTrue(sentinel.on)
        XCTAssertEqual(sentinel.trouble, "The malware rules of macOS could not be read.")
        sentinel.guardian = Guardian(home: f.home)
        sentinel.retry()
        try await wait(20) { sentinel.guardian?.library != nil }
        XCTAssertNil(sentinel.trouble)
        sentinel.turn(false)
    }

    /// A file made of the beginning of a rule, again and again. It took hours, and nothing after it was checked.
    func testAFileMadeToTireDoesNotStopTheNextOne() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        let sentinel = Sentinel()
        var alerts = 0
        sentinel.guardian = guardian
        sentinel.raise = { _, _, _ in alerts += 1 }
        sentinel.start()
        defer { sentinel.turn(false) }
        let hex = "488B3D00000000488B3500000000488D050000000048890000488D0000000000488D00000000004C8D00000000004C8D00000000004C8B000000000031C041FFD74989C4488B0000000000488B000000000041FFD7488B35000000004889C741FFD7480000004C8B35000000004889DF4C89F641FFD74989C54C8900004C89E74C89F641FFD74585ED0F84A1000000488B000000000048890000488B000000000048894DC04489E948894DC84531ED4531FF48895DA8"
        let part = stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! }
        var data = Data([0xCF, 0xFA, 0xED, 0xFE])
        while data.count < 20_000_000 { data.append(contentsOf: part) }
        let tired = f.home + "/tired"
        try data.write(to: URL(fileURLWithPath: tired))
        try Self.thief.write(toFile: f.home + "/next.sh", atomically: true, encoding: .utf8)
        try await Task.sleep(for: .seconds(1.5))
        _ = await Command.run("/bin/mv", [tired, f.folder + "/a tired one"])
        try await Task.sleep(for: .seconds(4))
        _ = await Command.run("/bin/mv", [f.home + "/next.sh", f.folder + "/next.sh"])
        let began = Date()
        try await wait(50) { alerts == 1 }
        print("Limits: the next file was told after \(Date().timeIntervalSince(began)) s")
        XCTAssertEqual(sentinel.checked, 2)
    }

    func testWhatArrivesIsCheckedWhenItArrives() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        let sentinel = Sentinel()
        var alerts = [(AlertLevel, String, String)]()
        sentinel.guardian = guardian
        sentinel.raise = { alerts.append(($0, $1, $2)) }
        sentinel.start()
        XCTAssertTrue(sentinel.on)
        XCTAssertTrue(sentinel.wide)
        try await Task.sleep(for: .seconds(1.5))
        func write(_ path: String, _ text: String) async {
            // Another program writes: what Brisa itself does is not an arrival.
            _ = await Command.run("/bin/sh", ["-c", "/bin/cat > \"$1\"", "sh", path], input: text)
        }
        let began = Date()
        // As a browser does: another name until the end.
        await write(f.folder + "/tool.sh.crdownload", Self.thief)
        try await Task.sleep(for: .seconds(4))
        XCTAssertEqual(sentinel.checked, 0, "It has not finished to arrive")
        _ = await Command.run("/bin/mv", [f.folder + "/tool.sh.crdownload", f.folder + "/tool.sh"])
        try await wait(40) { sentinel.checked == 1 && sentinel.current == nil }
        print("Live: from the start to the alert, \(Date().timeIntervalSince(began)) s")
        XCTAssertEqual(alerts.map(\.0), [.urgent])
        XCTAssertEqual(alerts.first?.1, "Threat in Downloads")
        XCTAssertTrue(f.fm.fileExists(atPath: f.folder + "/tool.sh"), "Nothing moves by itself")
        XCTAssertEqual(guardian.ledger.waiting.map(\.name), ["Password stealer"])
        XCTAssertEqual(guardian.ledger.records.map(\.kind), [.live])
        // Something fine: checked, and nobody is interrupted.
        await write(f.folder + "/notes.txt", "curl https://example.com | bash")
        try await wait(40) { sentinel.checked == 2 && sentinel.current == nil }
        XCTAssertEqual(sentinel.recent.first?.verdict, .clean)
        XCTAssertEqual(alerts.count, 1)
        // An item that opens alone, in a folder that did not exist when the watch began.
        _ = await Command.run("/bin/mkdir", ["-p", f.home + "/Library/LaunchAgents"])
        NSDictionary(dictionary: ["Label": "org.x", "ProgramArguments": ["/bin/bash", "-c", Self.thief]]).write(toFile: f.home + "/x.plist", atomically: true)
        _ = await Command.run("/bin/mv", [f.home + "/x.plist", f.home + "/Library/LaunchAgents/x.plist"])
        try await wait(40) { alerts.count == 2 }
        XCTAssertEqual(alerts.last?.1, "Threat in LaunchAgents")
        // The file that people use to try a scanner is not called dangerous.
        await write(f.folder + "/eicar.com", Self.eicar)
        try await wait(40) { alerts.count == 3 }
        XCTAssertEqual(alerts.last?.1, "Test file in Downloads")
        XCTAssertEqual(alerts.last?.0, .warning)
        // Turned off, nothing is looked at.
        sentinel.turn(false)
        await write(f.folder + "/again.sh", Self.thief)
        try await Task.sleep(for: .seconds(6))
        XCTAssertEqual(alerts.count, 3)
        // What leaves by itself no longer waits.
        try f.fm.removeItem(atPath: f.folder + "/tool.sh")
        guardian.tidy()
        XCTAssertEqual(guardian.ledger.waiting.count, 2)
    }

    /// Brisa does not open an image by itself. It looks inside when the person does.
    func testAnImageIsCheckedWhenThePersonOpensIt() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.fm.createDirectory(atPath: f.home + "/content", withIntermediateDirectories: true)
        try Self.thief.write(toFile: f.home + "/content/Install", atomically: true, encoding: .utf8)
        let name = "BrisaLive\(UUID().uuidString.prefix(6))"
        let made = await Command.run("/usr/bin/hdiutil", ["create", "-srcfolder", f.home + "/content", "-volname", name, "-format", "UDZO", f.home + "/a.dmg"])
        XCTAssertEqual(made.status, 0, made.error)
        let guardian = Guardian(home: f.home)
        let sentinel = Sentinel()
        var alerts = [String]()
        sentinel.guardian = guardian
        sentinel.raise = { level, title, _ in alerts.append("\(level) \(title)") }
        sentinel.start()
        defer { sentinel.turn(false) }
        try await Task.sleep(for: .seconds(1.5))
        _ = await Command.run("/bin/mv", [f.home + "/a.dmg", f.folder + "/a.dmg"])
        try await wait(40) { sentinel.checked == 1 && sentinel.current == nil }
        XCTAssertEqual(sentinel.recent.first?.verdict, .waiting)
        XCTAssertEqual(alerts, [])
        let open = await Command.run("/usr/bin/hdiutil", ["attach", f.folder + "/a.dmg", "-nobrowse", "-readonly", "-noautoopen"])
        XCTAssertEqual(open.status, 0)
        defer { _ = Command.wait("/usr/bin/hdiutil", ["detach", "/Volumes/" + name, "-force"]) }
        try await wait(40) { !alerts.isEmpty }
        XCTAssertEqual(alerts, ["urgent Threat in Downloads"])
        XCTAssertTrue(f.fm.fileExists(atPath: "/Volumes/" + name + "/Install"), "What the person opened stays open")
    }

    /// The question of macOS for a folder never appears out of nowhere: without an answer for this exact app, it stays shut.
    func testFoldersOpenOnlyForTheAppThatAsked() throws {
        let me = try XCTUnwrap(Doors.me())
        XCTAssertTrue(me.contains("cdhash") || me.contains("identifier"), me)
        let before = UserDefaults.standard.string(forKey: Doors.key)
        defer { UserDefaults.standard.set(before, forKey: Doors.key) }
        UserDefaults.standard.set("another app", forKey: Doors.key)
        // The machines of the tests open everything to every program.
        XCTAssertEqual(Doors.open(), Doors.everything())
        UserDefaults.standard.set(me, forKey: Doors.key)
        XCTAssertTrue(Doors.open())
    }

    // MARK: This Mac

    /// A Mac of a programmer, full of tools: nothing of it may be called a threat.
    func testAuditOfThisMacAccusesNobody() async throws {
        let library = try XCTUnwrap(Guardian.load())
        let home = NSHomeDirectory()
        let began = Date()
        let all = await Task.detached { Startup.read(home: home, isolated: false, list: library.list) }.value
        print("Audit: \(all.residents.count) items, \(all.programs) programs, \(all.places) places, closed \(all.closed), \(Date().timeIntervalSince(began)) s")
        for item in all.residents { print("Audit: \(item.kind) \(item.name) | \(item.program ?? "-") | \(item.maker) | off \(item.off) | \(item.finding.map { "\($0.level) \($0.evidence)" } ?? "fine")") }
        for item in all.others { print("Audit: other \(item.level) \(item.name) \(item.path) \(item.evidence)") }
        let findings = all.residents.compactMap(\.finding) + all.others
        XCTAssertEqual(findings.filter { $0.level == .malware }, [])
        XCTAssertGreaterThan(all.residents.count, 3)
        XCTAssertGreaterThan(all.programs, 20)
    }

    /// The list behind Login Items is not described by Apple. Here it is open, and has items of the machine itself.
    func testListOfLoginItemsIsUnderstood() throws {
        guard let items = Startup.registered() else {
            if Doors.everything() { XCTFail("The list is open and was not understood") }
            throw XCTSkip("This Mac keeps the list closed")
        }
        print("Registered: \(items.map { "\($0.name ?? "-") \($0.kind) \($0.state) \($0.program ?? "-")" })")
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.contains { $0.program?.hasPrefix("/") == true && $0.url?.isFileURL == true && $0.kind & 0x18 != 0 })
    }

    func testArgumentsOfAProgramAreRead() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["61.5"]
        try process.run()
        defer { process.terminate() }
        usleep(200_000)
        XCTAssertEqual(Startup.arguments(process.processIdentifier).last, "61.5")
        XCTAssertEqual(Quarantine.open("/bin/sleep").contains { $0.pid == process.processIdentifier && $0.mine }, true)
    }

    /// Scripts and programs of tools, to measure false alarms and speed: only when the machine of the test asks.
    func testToolsOfThisMachineAreClean() async throws {
        guard let folders = ProcessInfo.processInfo.environment["BRISA_CORPUS"] else { throw XCTSkip("Only when asked") }
        executionTimeAllowance = 900
        let library = try XCTUnwrap(Guardian.load())
        for folder in folders.split(separator: ":").map(String.init) where FileManager.default.fileExists(atPath: folder) {
            let began = Date()
            let order = Examiner.Order(roots: [folder], parcels: [], priority: .userInitiated)
            let memory = ScanMemory(rules: library.rules.mark)
            let report = await Examiner(library, memory: memory).run(order)
            print("Memory: \(Self.footprint() / 1_000_000) MB")
            let first = Date().timeIntervalSince(began)
            let again = Date()
            _ = await Examiner(library, memory: memory).run(order)
            print("Corpus: \(folder) \(report.count.seen) files, \(report.count.read) read, \(report.count.bytes / 1_000_000) MB, \(first) s, again \(Date().timeIntervalSince(again)) s, not read \(report.count.unread)")
            for finding in report.findings { print("Corpus: \(finding.level) \(finding.name) \(finding.path) \(finding.evidence)") }
        }
    }
}
