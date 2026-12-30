import AppKit
import BrisaCore
import XCTest

/// The services behind the newer screens, on real macOS and only on files of the test.
@MainActor
final class ServiceTests: XCTestCase {
    func testCommandGivesBothOutputsAndStops() async throws {
        let answer = await Command.run("/bin/sh", ["-c", "cat; echo late >&2; exit 3"], input: String(repeating: "x", count: 300_000))
        XCTAssertEqual(answer.status, 3)
        XCTAssertEqual(answer.out.count, 300_000)
        XCTAssertEqual(answer.error, "late\n")
        let missing = await Command.run("/none", [])
        XCTAssertEqual(missing.status, -1)
        // A program that does not read its input must not end the app.
        let deaf = await Command.run("/usr/bin/true", [], input: String(repeating: "x", count: 1_000_000))
        XCTAssertEqual(deaf.status, 0)
        let began = Date()
        let task = Task { await Command.run("/bin/sleep", ["30"]) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        _ = await task.value
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }

    /// Only compiled, never run: they would erase the Trash or ask for a password.
    func testScriptsForTheFinderAndTheAdministratorAreValid() async throws {
        let f = try Fixture()
        defer { f.clean() }
        // The validation runs only the first one, on a file of its own, and takes the file back.
        let folder = ProcessInfo.processInfo.environment["BRISA_SCRIPTS"] ?? f.home
        for (name, script) in [("trash", Finder.script(Finder.trashing)), ("empty", Finder.script(Finder.emptying)), ("admin", Administrator.lines)] {
            let answer = await Command.run("/usr/bin/osacompile", ["-o", folder + "/\(name).scpt"] + script)
            XCTAssertEqual(answer.status, 0, answer.error)
        }
    }

    // MARK: Malware

    /// The rules of this Mac have to be readable, almost all of them, and may not accuse macOS itself.
    func testRulesOfAppleAreReadAndAccuseNothingOfTheSystem() throws {
        let library = try XCTUnwrap(Guardian.load())
        XCTAssertGreaterThan(library.rules.count, 200)
        XCTAssertLessThan(library.rules.skipped, 20, "\(library.rules.skipped) rules left out")
        print("Rules: \(library.rules.count), left out: \(library.rules.skipped), version \(library.version ?? "unknown")")
        let began = Date()
        let result = MalwareScan.run(["/bin", "/System/Applications/Calculator.app"], rules: library.rules, hasher: { _, _ in "" })
        print("Read \(result.count.read) files, \(result.count.bytes / 1_000_000) MB in \(Date().timeIntervalSince(began)) s")
        XCTAssertGreaterThan(result.count.read, 20)
        XCTAssertEqual(result.findings, [])
    }

    func testSignatures() throws {
        let f = try Fixture()
        defer { f.clean() }
        XCTAssertEqual(SignatureCheck.verdict("/System/Applications/Calculator.app"), .good)
        XCTAssertEqual(SignatureCheck.verdict("/System/Applications/Calculator.app", whole: true), .good)
        try f.file("plain.sh", text: "#!/bin/sh\necho hi\n")
        XCTAssertEqual(SignatureCheck.verdict(f.folder + "/plain.sh"), .unsigned)
        // A signed program with some bytes changed. Many places, because part of the file is only filling.
        var data = try Data(contentsOf: URL(fileURLWithPath: "/bin/echo"))
        for index in stride(from: 4096, to: data.count - 4096, by: 512) { data[index] ^= 0x5A }
        try data.write(to: URL(fileURLWithPath: f.folder + "/echo"))
        XCTAssertNotEqual(SignatureCheck.verdict(f.folder + "/echo"), .good)
    }

    func testGuardianFindsReportsAndRemovesOnlyWhatWasConfirmed() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let name = "Strange \(UUID().uuidString).app"
        try f.dir(name + "/Contents")
        let sample = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-", "STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"].joined()
        try f.file(name + "/Contents/part", text: sample)
        let guardian = Guardian(home: f.home)
        guardian.check([f.folder])
        XCTAssertTrue(guardian.busy)
        try await wait { !guardian.busy }
        XCTAssertNil(guardian.problem)
        let threat = try XCTUnwrap(guardian.findings.first)
        XCTAssertEqual(threat.level, .malware)
        XCTAssertEqual(Guardian.target(threat), f.folder + "/" + name, "The whole app goes, not one file of it")
        XCTAssertTrue(f.fm.fileExists(atPath: threat.path), "Nothing moves by itself")
        guardian.remove(Finding(path: "/usr/bin/true", name: "x", level: .malware, reason: ""))
        XCTAssertNotNil(guardian.problem)
        guardian.reset()
        guardian.check([f.folder + "/missing"])
        try await wait { !guardian.busy }
        XCTAssertNotNil(guardian.problem)
        XCTAssertNil(guardian.finished, "What was not checked has no result")
    }

    /// The three ways malware arrives, made with the tools of macOS. What is found belongs to the file the person knows.
    func testArchivesInstallersAndImagesAreOpened() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let fm = f.fm
        try f.dir("content/Tool")
        let sample = ["X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-", "STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"].joined()
        try f.file("content/Tool/payload", text: sample)
        try f.file("content/readme.txt", text: "hello")
        // Archives may bring folders that do not let anything out. They have to go away all the same.
        try f.dir("content/Tool/closed")
        try f.file("content/Tool/closed/x", text: "x")
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: f.folder + "/content/Tool/closed")
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.folder + "/content/Tool/closed") }
        let content = f.folder + "/content"
        func make(_ program: String, _ arguments: [String]) async {
            let answer = await Command.run(program, arguments)
            XCTAssertEqual(answer.status, 0, program + answer.error)
        }
        try fm.createDirectory(atPath: f.folder + "/in", withIntermediateDirectories: false)
        await make("/usr/bin/ditto", ["-c", "-k", content, f.folder + "/in/a.zip"])
        await make("/usr/bin/pkgbuild", ["--root", content, "--identifier", "org.brisa.test", "--install-location", "/tmp/x", f.folder + "/in/b.pkg"])
        await make("/usr/bin/hdiutil", ["create", "-srcfolder", content, "-volname", "BrisaTest", "-format", "UDZO", f.folder + "/in/c.dmg"])
        try Data("not an archive".utf8).write(to: URL(fileURLWithPath: f.folder + "/in/d.zip"))
        // An installer inside an image, as most apps arrive.
        try fm.createDirectory(atPath: f.folder + "/outer", withIntermediateDirectories: false)
        try fm.copyItem(atPath: f.folder + "/in/b.pkg", toPath: f.folder + "/outer/Setup.pkg")
        await make("/usr/bin/hdiutil", ["create", "-srcfolder", f.folder + "/outer", "-volname", "BrisaOuter", "-format", "UDZO", f.folder + "/in/e.dmg"])
        // One more, already open by the person. It is read where it is and left open.
        await make("/usr/bin/hdiutil", ["create", "-srcfolder", content, "-volname", "BrisaOpen", "-format", "UDZO", f.folder + "/in/f.dmg"])
        await make("/usr/bin/hdiutil", ["attach", f.folder + "/in/f.dmg", "-nobrowse", "-readonly", "-noautoopen"])
        let guardian = Guardian(home: f.home)
        guardian.check([f.folder + "/in"])
        try await wait { !guardian.busy }
        XCTAssertNil(guardian.problem)
        let found = guardian.findings.filter { $0.level == .malware }
        XCTAssertEqual(found.map { ($0.path as NSString).lastPathComponent }, ["a.zip", "b.pkg", "c.dmg", "e.dmg", "f.dmg"])
        for (finding, place) in zip(found, ["Tool/payload", "Payload/Tool/payload", "Tool/payload", "Setup.pkg, ", "Tool/payload"]) {
            XCTAssertTrue(finding.reason.contains("Inside, in " + place), finding.reason)
        }
        XCTAssertEqual(guardian.opened, 6)
        XCTAssertEqual(guardian.count.unread, 1, "Only the file that is not an archive, and it is told")
        let left = try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.hasPrefix("Brisa-scan-") }
        XCTAssertEqual(left, [], "Nothing stays behind")
        let mounted = await Command.run("/sbin/mount", [])
        XCTAssertFalse(mounted.out.contains("Brisa-scan-"))
        XCTAssertTrue(mounted.out.contains("/Volumes/BrisaOpen"), "What the person opened stays open")
        _ = await Command.run("/usr/bin/hdiutil", ["detach", "/Volumes/BrisaOpen", "-force"])
    }

    /// An app without a signature in any folder, reached by a link, and an item that starts to open by itself while
    /// Brisa is running.
    func testWhatChangesWhileBrisaIsOpenIsSeen() async throws {
        let f = try Fixture()
        defer { f.clean() }
        try f.dir("Tools/Plain.app/Contents/MacOS")
        try f.file("Tools/Plain.app/Contents/MacOS/Plain", text: "#!/bin/sh\n")
        try f.fm.createSymbolicLink(atPath: f.home + "/shortcut", withDestinationPath: f.folder + "/Tools")
        let guardian = Guardian(home: f.home)
        await guardian.prepare()
        XCTAssertEqual(guardian.startup.residents.count, 0)
        guardian.check([f.home + "/shortcut"])
        try await wait { !guardian.busy }
        XCTAssertEqual(guardian.findings.map(\.name), ["Plain"])
        XCTAssertEqual(guardian.signed, 0)
        try f.fm.removeItem(atPath: f.folder + "/Tools")
        let agents = f.home + "/Library/LaunchAgents"
        try f.fm.createDirectory(atPath: agents + "/.hidden", withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(toFile: agents + "/.hidden/run", atomically: true, encoding: .utf8)
        NSDictionary(dictionary: ["Label": "org.test.agent", "Program": agents + "/.hidden/run"])
            .write(toFile: agents + "/org.test.agent.plist", atomically: true)
        guardian.quick()
        try await wait { !guardian.busy }
        XCTAssertEqual(guardian.startup.residents.map(\.name), ["org.test.agent"])
        let agent = try XCTUnwrap(guardian.findings.first { $0.name == "org.test.agent" })
        XCTAssertEqual(guardian.last?.found, 1)
        guardian.remove(agent)
        try await wait { guardian.findings.isEmpty && guardian.startup.residents.isEmpty }
        XCTAssertEqual(guardian.last?.found, 0, "What was solved is no longer said")
    }

    /// Real apps of other companies, whole: the scan may not accuse them.
    func testRealAppsAreClean() async throws {
        let apps = ["/Applications/Firefox.app"].filter { FileManager.default.fileExists(atPath: $0) }
        guard !apps.isEmpty else { throw XCTSkip("No app of another company here") }
        // Every file of the app is compared with its signature, for both processors. Virtual machines take a minute.
        executionTimeAllowance = 120
        let guardian = Guardian(home: "/nowhere")
        guardian.check(apps)
        try await wait { guardian.stage == "Looking for malware" }
        print("Signature in \(Date().timeIntervalSince(guardian.started)) s")
        try await wait { !guardian.busy }
        print("Checked \(apps.count) apps, \(guardian.count.seen) files, \(guardian.count.bytes / 1_000_000) MB in \(Date().timeIntervalSince(guardian.started)) s")
        XCTAssertEqual(guardian.findings, [])
        XCTAssertGreaterThan(guardian.count.read, 20)
        XCTAssertEqual(guardian.count.unread, 0, "The largest library of a browser is read too")
        XCTAssertEqual(guardian.signed, apps.count)
    }

    func testProtectionsAreReadFromTheSystem() async {
        let guardian = Guardian(home: "/nowhere")
        await guardian.readShields()
        print("Protections: \(guardian.shields)")
        XCTAssertGreaterThanOrEqual(guardian.shields.count, 3)
    }

    // MARK: Cleaning with open apps and with the Finder

    /// A cache of an app that is open: Brisa asks the app to quit, as with ⌘Q, and only then moves the files.
    func testOpenAppIsAskedToQuitFirst() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let id = "com.apple.calculator"
        func calculator() -> NSRunningApplication? {
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated }
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        defer { _ = calculator()?.terminate() }
        try await wait { calculator()?.isFinishedLaunching == true }
        let cache = f.home + "/Library/Caches/" + id
        try f.fm.createDirectory(atPath: cache, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 20_000).write(to: URL(fileURLWithPath: cache + "/data"))
        let model = LibraryModel(home: f.home)
        let monitor = Monitor()
        model.scan()
        try await wait { !model.busy }
        var query = Query()
        query.tier = .check
        query.category = .cache
        await model.markAll(query)
        XCTAssertEqual(model.selected.values.map(\.care), [.open])
        XCTAssertEqual(AppPolicy.holders(of: Array(model.selected.values), caches: f.home + "/Library/Caches").compactMap(\.bundleIdentifier), [id])
        model.clean(try XCTUnwrap(model.review()), appsConfirmed: false, monitor: monitor)
        try await wait { !model.cleaning && !model.report.isEmpty }
        XCTAssertNil(calculator())
        XCTAssertEqual(model.report.map(\.failure), [nil])
        XCTAssertFalse(f.fm.fileExists(atPath: cache + "/data"))
        model.restore(Set(model.report.map(\.id)), monitor: monitor)
        try await wait { !model.restoring }
        XCTAssertTrue(f.fm.fileExists(atPath: cache + "/data"))
    }

    /// The way used for apps of the administrator. The file comes back, and nothing in the Trash is erased.
    func testFinderMovesOneItem() async throws {
        let allowed = await Task.detached { Permissions.finder(ask: false) }.value
        guard allowed == .on else { throw XCTSkip("This machine did not allow the Finder") }
        let f = try Fixture()
        defer { f.clean() }
        let name = "Brisa's “odd” \(UUID().uuidString).txt"
        try f.file(name, text: "x")
        let path = f.folder + "/" + name
        let moved = try await Task.detached { try Finder.trash(URL(fileURLWithPath: path)) }.value
        XCTAssertFalse(f.fm.fileExists(atPath: path))
        let place = try XCTUnwrap(moved)
        XCTAssertTrue(place.path.contains("/.Trash/"), place.path)
        let count = await Finder.count()
        XCTAssertGreaterThan(try XCTUnwrap(count), 0)
        try f.fm.moveItem(at: place, to: URL(fileURLWithPath: path))
    }

    // MARK: Connections

    func testOneClickWritesAndTakesOut() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let file = f.home + "/.gemini/settings.json"
        try f.fm.createDirectory(atPath: f.home + "/.gemini", withIntermediateDirectories: true)
        try #"{"theme":"dark"}"#.write(toFile: file, atomically: true, encoding: .utf8)
        try f.fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        let links = Links(home: f.home, program: "/Applications/Brisa.app/Contents/MacOS/Brisa")
        func link(_ item: Connector) -> Links.Link? { links.list.first { $0.id == item } }
        XCTAssertEqual(link(.geminiCommand)?.installed, true)
        XCTAssertEqual(link(.claudeCode)?.installed, false)
        await links.set(.geminiCommand, true)
        XCTAssertNil(links.problem)
        XCTAssertEqual(link(.geminiCommand)?.state, .on)
        XCTAssertEqual(links.changed, .geminiCommand)
        XCTAssertEqual(try f.fm.attributesOfItem(atPath: file)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try String(contentsOfFile: file + ".before-brisa", encoding: .utf8), #"{"theme":"dark"}"#)
        await links.set(.geminiCommand, false)
        XCTAssertEqual(link(.geminiCommand)?.state, .off)
        XCTAssertTrue(try String(contentsOfFile: file, encoding: .utf8).contains("dark"))
        try "{ broken".write(toFile: file, atomically: true, encoding: .utf8)
        await links.set(.geminiCommand, true)
        XCTAssertNotNil(links.problem)
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "{ broken")
    }

    // MARK: Chat

    func testKeychainKeepsAndForgets() {
        let name = "test-" + UUID().uuidString
        defer { _ = Vault.keychain.write(name, nil) }
        XCTAssertNil(Vault.keychain.read(name))
        XCTAssertTrue(Vault.keychain.write(name, "one"))
        XCTAssertTrue(Vault.keychain.write(name, "two"))
        XCTAssertEqual(Vault.keychain.read(name), "two")
        XCTAssertTrue(Vault.keychain.write(name, nil))
        XCTAssertNil(Vault.keychain.read(name))
    }

    func testChatKeepsTheKeyApartAndSendsTheReadings() async throws {
        let vault = Vault.memory()
        let sent = Requests()
        let talk = Talk(vault: vault) { request in
            await sent.add(request)
            if request.body.isEmpty {
                let good = request.headers["authorization"] == "Bearer good"
                return (good ? 200 : 401, Data(#"{"data":[{"id":"gpt-9","created":2}]}"#.utf8))
            }
            return (200, Data(#"{"output":[{"type":"message","content":[{"text":"Fine.\n[[cleanup]]"}]}]}"#.utf8))
        }
        XCTAssertFalse(talk.answers)
        let refused = await talk.connect(.openai, key: "bad")
        XCTAssertEqual(refused, "OpenAI did not accept this key. Copy it again, whole.")
        XCTAssertNil(talk.problem, "It is said beside the field, not in the conversation")
        XCTAssertNil(vault.read("OpenAI"), "A key that does not work is not kept")
        let accepted = await talk.connect(.openai, key: "good")
        XCTAssertNil(accepted)
        XCTAssertEqual(vault.read("OpenAI"), "good")
        XCTAssertEqual(talk.chosen[.openai], "gpt-9")
        talk.ask("Hot?") { "CPU: 50 °C" }
        XCTAssertTrue(talk.busy)
        try await wait { !talk.busy }
        XCTAssertEqual(talk.messages.map(\.text), ["Hot?", "Fine."])
        XCTAssertEqual(talk.messages.last?.actions, [.cleanup])
        let last = await sent.last
        XCTAssertTrue(String(decoding: try XCTUnwrap(last).body, as: UTF8.self).contains("CPU: 50 °C"))
        talk.forget(.openai)
        XCTAssertNil(vault.read("OpenAI"))
        XCTAssertFalse(talk.answers)
    }

    /// The choice of what goes belongs to the conversation, not to the screen.
    func testWhatThePersonTakesOutStaysOut() throws {
        let name = "org.brisa.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let talk = Talk(vault: .memory(), store: store) { _ in (500, Data()) }
        XCTAssertEqual(talk.subjects, Set(ReadingKind.allCases))
        talk.subjects.remove(.processes)
        let later = Talk(vault: .memory(), store: store) { _ in (500, Data()) }
        XCTAssertFalse(later.subjects.contains(.processes))
        XCTAssertTrue(later.subjects.contains(.network))
    }

    func testChatGivesTheQuestionBackAfterAProblem() async throws {
        let talk = Talk(vault: .memory()) { request in
            request.body.isEmpty ? (200, Data(#"{"data":[{"id":"gpt-9"}]}"#.utf8)) : (429, Data(#"{"error":{"message":"No credit"}}"#.utf8))
        }
        _ = await talk.connect(.openai, key: "k")
        talk.ask("Hot?") { "" }
        try await wait { !talk.busy }
        XCTAssertTrue(talk.messages.isEmpty)
        XCTAssertEqual(talk.draft, "Hot?")
        XCTAssertTrue(talk.problem?.contains("No credit") == true)
    }

    // MARK: Blocking

    func testBlockerBlocksAndUnblocksInOneStep() async throws {
        let f = try Fixture()
        defer { f.clean() }
        let hosts = "127.0.0.1 localhost\n"
        try hosts.write(toFile: f.home + "/hosts", atomically: true, encoding: .utf8)
        let plan = BlockPlan(hosts: f.home + "/hosts", rules: f.home + "/rules", daemon: f.home + "/daemon", live: false)
        let blocker = Blocker(plan: plan, store: nil)
        let refused = await blocker.block("192.168.1.1", needed: ["192.168.1.1"])
        XCTAssertFalse(refused)
        XCTAssertNotNil(blocker.problem)
        let half = await blocker.block("example.com, not a site")
        XCTAssertFalse(half, "One that is not understood stops the others, so that nothing is a surprise")
        XCTAssertEqual(plan.current(), BlockList())
        XCTAssertEqual(try String(contentsOfFile: f.home + "/hosts", encoding: .utf8), hosts)
        let done = await blocker.block("example.com 198.51.100.7")
        XCTAssertTrue(done)
        XCTAssertNil(blocker.problem)
        XCTAssertEqual(plan.current(), BlockList(sites: ["example.com"], addresses: ["198.51.100.7"]))
        XCTAssertEqual(blocker.current, plan.current())
        await blocker.unblock(["example.com"])
        XCTAssertEqual(plan.current().entries, ["198.51.100.7"])
        await blocker.unblock(["198.51.100.7"])
        XCTAssertTrue(blocker.current.isEmpty)
        XCTAssertNil(blocker.report)
        XCTAssertEqual(try String(contentsOfFile: f.home + "/hosts", encoding: .utf8), hosts)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.home).filter { $0 != "Downloads" }, ["hosts"])
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<4400 where !done() { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(done(), "It did not end in 110 seconds")
    }
}

private actor Requests {
    private(set) var last: Chat.Request?
    func add(_ request: Chat.Request) { last = request }
}
