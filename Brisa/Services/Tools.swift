import AppKit
import BrisaCore
import Observation
import Security
import os

/// Runs a program of the system and waits for its answer. Arguments go one by one, never through a shell.
final class Command: @unchecked Sendable {
    struct Answer: Sendable {
        let status: Int32
        let out, error: String
    }
    private let lock = NSLock()
    private let process = Process()
    private var stopped = false

    static func run(
        _ program: String, _ arguments: [String], input: String? = nil, folder: URL? = nil,
        environment: [String: String]? = nil, line: (@Sendable (String) -> Void)? = nil
    ) async -> Answer {
        let command = Command()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { next in
                DispatchQueue.global(qos: .userInitiated).async {
                    next.resume(
                        returning: command.wait(
                            program, arguments, input: input, folder: folder, environment: environment, line: line))
                }
            }
        } onCancel: {
            command.stop()
        }
    }

    /// Never on the main thread.
    static func wait(_ program: String, _ arguments: [String]) -> Answer {
        Command().wait(program, arguments, input: nil, folder: nil, environment: nil, line: nil)
    }

    private func stop() {
        lock.withLock {
            stopped = true
            if process.isRunning { process.terminate() }
        }
    }

    private func wait(
        _ program: String, _ arguments: [String], input: String?, folder: URL?, environment: [String: String]?,
        line: (@Sendable (String) -> Void)?
    ) -> Answer {
        let out = Pipe()
        let error = Pipe()
        let source = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = out
        process.standardError = error
        process.standardInput = input == nil ? FileHandle.nullDevice : source
        if let folder { process.currentDirectoryURL = folder }
        if let environment { process.environment = environment }
        let problem: String? = lock.withLock {
            guard !stopped else { return "Stopped" }
            do {
                try process.run()
                return nil
            } catch { return error.localizedDescription }
        }
        if let problem { return Answer(status: -1, out: "", error: problem) }
        if let input {
            let handle = source.fileHandleForWriting
            // A program that ends early would otherwise end Brisa too, with a signal.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global(qos: .userInitiated).async {
                try? handle.write(contentsOf: Data(input.utf8))
                try? handle.close()
            }
        }
        // Both are read at the same time: a full pipe would stop the program for ever.
        let late = OSAllocatedUnfairLock(initialState: Data())
        let group = DispatchGroup()
        let failures = error.fileHandleForReading
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = (try? failures.readToEnd()) ?? nil
            late.withLock { $0 = data ?? Data() }
            group.leave()
        }
        var all = Data()
        var rest = Data()
        while case let part = out.fileHandleForReading.availableData, !part.isEmpty {
            all.append(part)
            guard let line else { continue }
            rest.append(part)
            while let end = rest.firstIndex(of: 10) {
                line(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
                rest = Data(rest[rest.index(after: end)...])
            }
        }
        group.wait()
        process.waitUntilExit()
        return Answer(
            status: process.terminationStatus, out: String(decoding: all, as: UTF8.self),
            error: String(decoding: late.withLock { $0 }, as: UTF8.self))
    }
}

/// A short text for the person, about something that did not happen.
struct Problem: LocalizedError, Sendable, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// What only the Finder may do: move an app of the administrator, with the password, and empty the Trash.
enum Finder {
    static let trashing = [
        "tell application \"Finder\" to set gone to (delete (POSIX file (item 1 of argv) as alias)) as alias",
        "return POSIX path of gone",
    ]
    static let emptying = [
        "tell application \"Finder\"", "if (count items of trash) > 0 then empty trash", "repeat 20 times",
        "if (count items of trash) = 0 then exit repeat", "delay 0.5", "end repeat", "return count items of trash",
        "end tell",
    ]
    /// The path goes as an argument, never inside the script.
    static func script(_ lines: [String]) -> [String] {
        (["on run argv", "with timeout of 900 seconds"] + lines + ["end timeout", "end run"]).flatMap { ["-e", $0] }
    }
    private static func ask(_ lines: [String], _ arguments: [String] = []) -> Command.Answer {
        Command.wait("/usr/bin/osascript", script(lines) + arguments)
    }

    private static func problem(_ answer: Command.Answer) -> Problem? {
        guard answer.status != 0 else { return nil }
        if answer.error.contains("-1743") {
            return Problem("Allow Brisa to use the Finder in Privacy & Security › Automation.")
        }
        if answer.error.contains("-128") { return Problem("You cancelled it.") }
        return Problem("The Finder did not do it.")
    }

    static func trash(_ url: URL) throws -> URL? {
        let answer = ask(trashing, [url.path])
        if let problem = problem(answer) { throw problem }
        let path = answer.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
    }

    /// How many items wait in the Trash. Only when the Finder already accepts Brisa, so it never opens a question.
    static func count() async -> Int? {
        await Task.detached(priority: .utility) {
            guard Permissions.finder(ask: false) == .on else { return nil }
            let answer = ask(["tell application \"Finder\" to return count items of trash"])
            return Int(answer.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }

    static func empty() async -> Problem? {
        await Task.detached(priority: .userInitiated) {
            let answer = ask(emptying)
            if let problem = problem(answer) { return problem }
            let left = Int(answer.out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            return left == 0 ? nil : Problem("The Finder kept \(left == 1 ? "1 item" : "\(left) items") in the Trash. Something may be using it.")
        }.value
    }
}

/// The way to the Trash for one item. The Finder is asked only when the item belongs to the administrator.
enum Mover {
    static func move(_ url: URL, elevated: Bool = false) throws -> URL? {
        do {
            var target: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &target)
            return target as URL?
        } catch let error as CocoaError
            where [.fileWriteNoPermission, .fileReadNoPermission].contains(error.code)
            && (elevated || url.path.hasPrefix("/Applications/"))
        {
            return try Finder.trash(url)
        }
    }
}

/// Runs a script with the password of the administrator, asked by macOS. Brisa never sees it.
enum Administrator {
    static let lines = [
        "-e", "on run argv", "-e",
        "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges", "-e", "end run",
    ]
    static func run(_ script: String, reason: String) async -> Problem? {
        let answer = await Command.run("/usr/bin/osascript", lines + [script, reason])
        guard answer.status != 0 else { return nil }
        if answer.error.contains("-128") { return Problem("Nothing changed. The password was not given.") }
        let detail = answer.error.split(separator: "\n").last.map(String.init) ?? ""
        return Problem("macOS did not accept the change. " + detail.prefix(160))
    }
}

/// Asks macOS what it would answer to this copy of Brisa. Nothing opens and nothing is read. Apple does not document this
/// function, so without it the answer is nil and the other ways go on.
enum Consent {
    static let disk = "kTCCServiceSystemPolicyAllFiles"
    static let apps = "kTCCServiceSystemPolicyAppBundles"
    static let folders = ["Downloads", "Documents", "Desktop"].map { "kTCCServiceSystemPolicy\($0)Folder" }

    private typealias Ask = @convention(c) @Sendable (CFString, CFDictionary?) -> Int32
    private static let ask: Ask? = {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY),
            let function = dlsym(framework, "TCCAccessPreflight")
        else { return nil }
        return unsafeBitCast(function, to: Ask.self)
    }()

    static func answer(_ service: String) -> Grant.Answer? {
        guard let ask else { return nil }
        switch ask(service as CFString, nil) {
        case 0: return .given
        case 1: return .refused
        default: return .unknown
        }
    }

    /// One answer for several: given when all are, refused when one is.
    static func answer(_ services: [String]) -> Grant.Answer? {
        let all = services.compactMap { answer($0) }
        guard all.count == services.count else { return nil }
        return all.allSatisfy { $0 == .given } ? .given : all.contains(.refused) ? .refused : .unknown
    }
}

/// How this copy of Brisa was signed.
enum Signature {
    /// What macOS keeps with a permission when the app has no identity. It changes in each build.
    static let mine: Data? = facts()[kSecCodeInfoUnique as String] as? Data
    /// Without an identity, the permissions last only until the next build.
    static let passing = (facts()[kSecCodeInfoFlags as String] as? NSNumber).map { $0.uint32Value & 2 != 0 } ?? false

    private static func facts() -> [String: Any] {
        var code: SecCode?
        var file: SecStaticCode?
        var facts: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess,
            let file, SecCodeCopySigningInformation(file, [], &facts) == errSecSuccess
        else { return [:] }
        return facts as? [String: Any] ?? [:]
    }
}

/// What Brisa may do on this Mac, as macOS tells it. Nothing here opens a question by itself.
@MainActor @Observable final class Permissions {
    typealias State = Grant
    /// The signature of the last build that had each permission.
    private static let builds = "permissionsBuilds"
    static let seen = "permissionsSeen"
    /// The person knows and does not want to be reminded.
    static let quiet = "permissionsQuiet"
    private(set) var disk = State.off
    private(set) var finder = State.ask
    private(set) var folders = State.ask
    /// Nil while macOS does not tell.
    private(set) var apps: State?
    /// Notifications of macOS, for the alerts.
    private(set) var notices = State.ask
    private(set) var askingNotices = false
    private(set) var asking = false
    /// What macOS answered when this copy opened.
    @ObservationIgnored private var first: [String: Grant.Answer]?
    private let isolated: Bool

    init() {
        #if DEBUG
            isolated = ProcessInfo.processInfo.environment["BRISA_TEST_HOME"] != nil
        #else
            isolated = false
        #endif
    }

    /// The most useful one. Without it, macOS hides folders of other apps, the Trash and more.
    var missing: Bool { !disk.given }

    /// Shown by itself only the first time the app opens.
    var never: Bool { !isolated && missing && !UserDefaults.standard.bool(forKey: Self.seen) }

    func refresh() async {
        let (reads, finder, register, answers) = await Task.detached(priority: .utility) {
            var answers = [String: Grant.Answer]()
            for name in [Consent.disk, Consent.apps] { answers[name] = Consent.answer(name) }
            return (Self.readsEverything(), Self.finder(ask: false), Self.managesApps(), answers)
        }.value
        let first = self.first ?? answers
        self.first = first
        disk = grant(Consent.disk, answers, first, works: reads) ?? .off
        apps = answers[Consent.apps] == nil ? register : grant(Consent.apps, answers, first)
        self.finder = finder
        if disk == .on {
            folders = .on
        } else if let answer = await Task.detached(priority: .utility, operation: { Consent.answer(Consent.folders) }).value {
            // These count at once, also for the copy that is open.
            folders = Grant.read(answer: answer, first: answer) ?? .ask
        } else if folders == .off {
            // Already decided once, so reading again asks nothing and shows a change made in System Settings.
            folders = await Self.readsFolders() ? .on : .off
        }
        #if DEBUG
            // For the pictures of what a test machine does not have.
            switch ProcessInfo.processInfo.environment["BRISA_TEST_PERMISSIONS"] {
            case "later": (disk, apps, folders) = (.later, .old, .ask)
            case "old": (disk, apps, folders) = (.old, .old, .on)
            default: break
            }
        #endif
        await refreshNotices()
    }

    /// Remembers which build had the permission, to tell a refusal from a build that macOS does not know yet.
    private func grant(_ name: String, _ answers: [String: Grant.Answer], _ first: [String: Grant.Answer], works: Bool? = nil) -> State? {
        var builds = UserDefaults.standard.dictionary(forKey: Self.builds) as? [String: Data] ?? [:]
        let state = Grant.read(answer: answers[name], first: first[name], works: works, last: builds[name], mine: Signature.mine)
        guard !isolated, let state, state != .old else { return state }
        let new = state.given ? Signature.mine : nil
        if builds[name] != new {
            builds[name] = new
            UserDefaults.standard.set(builds, forKey: Self.builds)
        }
        return state
    }

    /// While its question is open, macOS already answers "no", and that is not the answer of the person.
    func refreshNotices() async {
        let state = await Notices.state()
        if !askingNotices { notices = state }
    }
    func askNotices() async {
        guard !askingNotices else { return }
        if notices == .off { return Notices.openSettings() }
        askingNotices = true
        notices = await Notices.ask()
        askingNotices = false
    }

    private nonisolated static func readsFolders() async -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return await Task.detached(priority: .userInitiated) {
            ["Downloads", "Documents", "Desktop"].allSatisfy {
                (try? FileManager.default.contentsOfDirectory(atPath: home + "/" + $0)) != nil
            }
        }.value
    }

    /// The register of permissions itself opens only for apps with full access. Trying it asks nothing.
    private nonisolated static func readsEverything() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let handle = open(home + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard handle >= 0 else { return false }
        close(handle)
        return true
    }

    /// What the lists that take a dragged app say about this one.
    func state(of pane: PrivacyPane) -> State? { pane == .disk ? disk : pane == .apps ? apps : nil }

    /// There is no question for this one that shows nothing to the person. The register tells, to apps with full access.
    private nonisolated static func managesApps() -> State? {
        guard let app = Bundle.main.bundleIdentifier else { return nil }
        let file = "/Library/Application Support/com.apple.TCC/TCC.db"
        var answer: State?
        for path in [file, FileManager.default.homeDirectoryForCurrentUser.path + file] {
            do {
                guard let entry = try Register.entry("kTCCServiceSystemPolicyAppBundles", app: app, at: path) else {
                    answer = answer ?? .ask
                    continue
                }
                guard entry.allowed else { return .off }
                return entry.signature.map(isThisApp) ?? true ? .on : .old
            } catch { continue }
        }
        return answer
    }

    private nonisolated static func isThisApp(_ signature: Data) -> Bool {
        var rule: SecRequirement?
        var code: SecCode?
        guard SecRequirementCreateWithData(signature as CFData, [], &rule) == errSecSuccess, let rule,
            SecCodeCopySelf([], &code) == errSecSuccess, let code
        else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }

    nonisolated static func finder(ask: Bool) -> State {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        guard let address = target.aeDesc else { return .ask }
        let status = AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, ask)
        return status == noErr ? .on : status == OSStatus(errAEEventNotPermitted) ? .off : .ask
    }

    func askFinder() async {
        if finder == .off { return PrivacyPane.automation.open() }
        asking = true
        finder = await Task.detached(priority: .userInitiated) { Self.finder(ask: true) }.value
        asking = false
    }

    /// Reading a folder is what makes macOS ask.
    func askFolders() async {
        if folders == .off { return PrivacyPane.files.open() }
        asking = true
        let reads = await Self.readsFolders()
        let answer = await Task.detached(priority: .utility) { Consent.answer(Consent.folders) }.value
        folders = reads ? .on : Grant.read(answer: answer, first: answer, works: false) ?? .off
        asking = false
    }
}
