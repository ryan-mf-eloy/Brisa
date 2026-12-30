import AppKit
import BrisaCore
import CoreServices
import Observation
import Security
import os

/// Tells what changes in a few folders. Nothing is opened: macOS says the names.
private final class Watcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.brisa.sentinel", qos: .utility)
    private var arrivals: Arrivals
    private var stream: FSEventStreamRef?
    private var timer: DispatchSourceTimer?
    private let ready: @Sendable ([String]) -> Void

    init(_ places: [String], ready: @escaping @Sendable ([String]) -> Void) {
        arrivals = Arrivals(places)
        self.ready = ready
    }

    func start() -> Bool {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info, let list = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            let watcher = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            watcher.take((0..<min(count, list.count)).map { (list[$0], flags[$0]) })
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, arrivals.places as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(flags))
        else { return false }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        return FSEventStreamStart(stream)
    }

    func stop() {
        // After this nothing arrives anymore, so the object can go.
        queue.sync {
            timer?.cancel()
            timer = nil
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
        }
    }

    private func take(_ events: [(String, FSEventStreamEventFlags)]) {
        let now = Date()
        for (path, flags) in events {
            func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }
            // Too much happened at once for macOS to say each name: the whole folder is looked at.
            let lost = has(kFSEventStreamEventFlagMustScanSubDirs)
            let folder = has(kFSEventStreamEventFlagItemIsDir) || lost
            let new = has(kFSEventStreamEventFlagItemCreated) || has(kFSEventStreamEventFlagItemRenamed) || lost
            let gone = has(kFSEventStreamEventFlagItemRemoved) && !new
            if !gone { arrivals.note(path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path, folder: folder, new: new, at: now) }
        }
        guard !arrivals.isEmpty, timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(300))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    private func tick() {
        let list = arrivals.ready()
        if arrivals.isEmpty {
            // Without anything to wait for, there is no clock running.
            timer?.cancel()
            timer = nil
        }
        if !list.isEmpty { ready(list) }
    }
}

/// Folders that macOS opens to an app only after asking the person. Brisa remembers the answer, because the only way to
/// ask macOS is to open the folder, and that is what makes the question appear out of nowhere.
enum Doors {
    static let key = "foldersAllowedFor"
    /// macOS gives the permission to this exact app. After Brisa is built again it is another one, and macOS asks again.
    static func me() -> String? {
        var code: SecCode?
        var file: SecStaticCode?
        var rule: SecRequirement?
        var text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
            SecCodeCopyDesignatedRequirement(file, [], &rule) == errSecSuccess, let rule, SecRequirementCopyString(rule, [], &text) == errSecSuccess
        else { return nil }
        return text as String?
    }
    /// The register of permissions opens only with full access, and trying it asks nothing.
    static func everything() -> Bool {
        let handle = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard handle >= 0 else { return false }
        close(handle)
        return true
    }
    static func open() -> Bool {
        if everything() { return true }
        guard let known = UserDefaults.standard.string(forKey: key) else { return false }
        return known == me()
    }
    /// Opens the folders now, because the person asked for it. macOS puts its question if it has to.
    static func knock(_ folders: [String]) -> Bool {
        let all = folders.filter { FileManager.default.fileExists(atPath: $0) }.allSatisfy { (try? FileManager.default.contentsOfDirectory(atPath: $0)) != nil }
        UserDefaults.standard.set(all ? me() : nil, forKey: key)
        return all
    }
    private static func open(_ path: String, _ flags: Int32) -> Int32 { Darwin.open(path, flags) }
}

/// Checks what arrives on the Mac at the moment it arrives: downloads, what is put on the Desktop, new apps and new items
/// that open alone. It is light, quiet when everything is fine, and never moves anything. It also makes the scans that the
/// person chose to have from time to time.
@MainActor @Observable final class Sentinel {
    enum Verdict: Sendable, Equatable {
        case clean, found, unread
        /// An image that nobody opened yet.
        case waiting
    }
    struct Arrival: Identifiable, Equatable {
        let id = UUID()
        let path: String
        let date: Date
        let verdict: Verdict
        var name: String { (path as NSString).lastPathComponent }
    }
    static let key = "liveProtection"

    private(set) var on = false
    /// It is on and does not work, and why.
    private(set) var trouble: String?
    /// Downloads and the Desktop too. They open only with a permission.
    private(set) var wide = false
    private(set) var asking = false
    private(set) var refused = false
    /// What is being checked now.
    private(set) var current: String?
    private(set) var recent = [Arrival]()
    private(set) var checked = 0
    /// Only counts for today.
    private var day = Date.distantPast

    /// Connected by the app. The first two say how serious it is and a title, and the last one explains.
    var raise: ((AlertLevel, String, String) -> Void)?
    var guardian: Guardian?
    private var watcher: Watcher?
    private var queue = [String]()
    private var working = false
    private var clock: Task<Void, Never>?
    private var told = Set<String>()
    private var mounts: NSObjectProtocol?

    /// Called once, when the app opens.
    func start() {
        guard let guardian else { return }
        on = guardian.isolated || UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
        if on { watch() }
        guard clock == nil, !guardian.isolated else { return }
        clock = Task { [weak self] in
            // Not in the first minute, which belongs to the person.
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                await self?.round()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }

    func turn(_ value: Bool) {
        on = value
        if guardian?.isolated != true { UserDefaults.standard.set(value, forKey: Self.key) }
        if value { watch() } else {
            rest()
            trouble = nil
        }
    }

    /// Asks macOS for Downloads and the Desktop, after a click.
    func widen() {
        guard let home = guardian?.home, !asking else { return }
        asking = true
        Task {
            let folders = [home + "/Downloads", home + "/Desktop"]
            let open = await Task.detached(priority: .userInitiated) { Doors.knock(folders) }.value
            asking = false
            refused = !open
            if on { watch() }
        }
    }

    /// The person may have changed the permissions in System Settings.
    func review() {
        guard on, let guardian, !guardian.isolated, Doors.open() != wide else { return }
        watch()
    }

    /// The interface tests also show how it looks before the person allows the folders.
    private static var shut: Bool {
        #if DEBUG
            return ProcessInfo.processInfo.environment["BRISA_TEST_SHUT"] != nil
        #else
            return false
        #endif
    }

    private func rest() {
        watcher?.stop()
        watcher = nil
        if let mounts { NSWorkspace.shared.notificationCenter.removeObserver(mounts) }
        mounts = nil
        queue = []
        current = nil
    }

    private func watch() {
        guard let guardian else { return }
        rest()
        let home = Examiner.real(guardian.home)
        wide = guardian.isolated ? !Self.shut : Doors.open()
        if wide { refused = false }
        var places = guardian.isolated ? [] : ["/Applications", "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools"]
        places += [home + "/Applications", home + "/Library/LaunchAgents"]
        if wide { places += [home + "/Downloads", home + "/Desktop"] }
        let watcher = Watcher(places) { [weak self] list in Task { @MainActor in self?.take(list) } }
        guard watcher.start() else {
            trouble = "macOS did not let Brisa follow the folders."
            return
        }
        self.watcher = watcher
        trouble = nil
        // Without rules nothing can be compared. Better to know it now than when something arrives.
        Task { await learn() }
        // An image is looked into when the person opens it. Reading a volume may need a permission, so only with full access.
        guard guardian.isolated || Doors.everything() else { return }
        mounts = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            guard let volume = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path else { return }
            Task { @MainActor in await self?.opened(volume) }
        }
    }

    private func learn() async {
        guard let guardian else { return }
        await guardian.equip()
        guard on, watcher != nil else { return }
        trouble = guardian.library == nil ? "The malware rules of macOS could not be read." : nil
    }

    /// The person may try again.
    func retry() { if on { watch() } }

    private func opened(_ volume: String) async {
        let answer = await Command.run("/usr/bin/hdiutil", ["info", "-plist"])
        guard let image = Parcel.image(at: volume, Data(answer.out.utf8)), !image.contains("/Brisa-scan-") else { return }
        // In the tests, only what they made.
        if let guardian, guardian.isolated, !image.hasPrefix(Examiner.real(guardian.home)) { return }
        take([image])
    }

    // MARK: Checks

    private func take(_ paths: [String]) {
        guard on else { return }
        let own = Bundle.main.bundleURL.path
        for path in paths where !queue.contains(path) && path != own { queue.append(path) }
        guard !working else { return }
        working = true
        Task {
            while on, !queue.isEmpty {
                let path = queue.removeFirst()
                current = (path as NSString).lastPathComponent
                await check(path)
            }
            current = nil
            working = false
        }
    }

    private func check(_ path: String) async {
        guard let guardian, FileManager.default.fileExists(atPath: path) else { return }
        await learn()
        guard let library = guardian.library else { return note(path, .unread) }
        let began = Date()
        // An app that updates itself brings back thousands of files that the last scan already read.
        var memory = memory(library)
        if path.hasSuffix(".app"), let known = await guardian.recall(library) { memory = known }
        let examiner = Examiner(library, memory: memory, ledger: guardian.ledger)
        guardian.others.append(examiner)
        var order = Examiner.Order(roots: [path], parcels: [path])
        order.everything = !path.hasSuffix(".app")
        order.fresh = ["/Downloads/", "/Desktop/"].contains(where: path.contains)
        order.priority = .utility
        order.limit = 600
        order.images = false
        // An item that opens alone is judged by what it opens, and that is checked too.
        let alone = path.hasSuffix(".plist") && path.contains("/Library/Launch")
        var found = [Finding]()
        if alone {
            await guardian.prepare(again: true, quiet: true)
            let item = guardian.startup.residents.first { $0.place == path }
            if let finding = item?.finding { found.append(finding) }
            if let program = item?.program, item?.maker != .apple, FileManager.default.fileExists(atPath: program) { order.roots.append(program) }
        }
        let report = await examiner.run(order)
        guardian.others.removeAll { $0 === examiner }
        found = Guardian.merge(found, report.findings)
        let bad = found.contains { $0.level != .notice }
        note(path, bad ? .found : !report.waiting.isEmpty ? .waiting : report.count.unread > 0 ? .unread : .clean)
        let new = guardian.receive(found, from: path, count: report.count, seconds: Date().timeIntervalSince(began))
        tell(new, path)
    }

    /// A file that arrives again, as an app that updates itself, is read again only where it changed.
    private var known: (mark: UInt64, memory: ScanMemory)?
    private func memory(_ library: Library) -> ScanMemory {
        if let known, known.mark == library.rules.mark { return known.memory }
        let memory = ScanMemory(rules: library.rules.mark)
        known = (library.rules.mark, memory)
        return memory
    }

    private func note(_ path: String, _ verdict: Verdict) {
        if !Calendar.current.isDateInToday(day) {
            day = Date()
            checked = 0
        }
        checked += 1
        recent.removeAll { $0.path == path }
        recent.insert(Arrival(path: path, date: Date(), verdict: verdict), at: 0)
        if recent.count > 12 { recent.removeLast() }
    }

    /// Only what cannot wait. An app without a signature is common, and macOS itself already stops it.
    private func tell(_ new: [Finding], _ path: String) {
        let loud = new.filter { $0.level == .malware || ($0.level == .suspicious && $0.source != .signature) }
        guard let worst = Guardian.cases(loud).first else { return }
        let name = (path as NSString).lastPathComponent
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        if worst.main.harm == .sample {
            raise?(.warning, "Test file in \(folder)", "“\(name)” is the harmless file that checks a scanner. The live protection works.")
        } else if worst.main.level == .malware {
            raise?(.urgent, "Threat in \(folder)", "“\(name)” is dangerous: \(worst.main.name). Nothing was moved. Open Security to put it in quarantine.")
        } else {
            raise?(.warning, "Look at “\(name)”", worst.main.reason + " If you do not know it, open Security.")
        }
    }

    // MARK: From time to time

    /// What opens alone may change without a new file, as the settings of the Terminal or a table of cron. And the scan by
    /// schedule, when its day comes.
    private func round() async {
        guard let guardian else { return }
        guardian.tidy()
        if on, guardian.startup.looked.map({ Date().timeIntervalSince($0) > 6 * 3600 }) ?? true {
            await guardian.prepare(again: true, quiet: true)
            for finding in guardian.startup.findings where finding.level == .malware && told.insert(finding.id).inserted {
                let new = guardian.receive([finding], from: finding.path, count: ScanCount(), seconds: 0)
                if !new.isEmpty { raise?(.urgent, "Something opens alone and is not safe", "\(finding.name). \(finding.reason) Open Security to see what to do.") }
            }
        }
        await scan(guardian)
    }

    private func scan(_ guardian: Guardian) async {
        let store = UserDefaults.standard
        let pace = store.string(forKey: Guardian.pace).flatMap(ScanPace.init(rawValue:)) ?? .never
        let since = max(guardian.last?.date ?? .distantPast, store.object(forKey: Guardian.paceSince) as? Date ?? .distantPast)
        let info = ProcessInfo.processInfo
        // Not with a tired battery, and not while the Mac is hot.
        guard pace.due(since: since), !info.isLowPowerModeEnabled, info.thermalState.rawValue < 2 else { return }
        guard let new = await guardian.patrol(personal: Doors.open()) else { return }
        report(new)
    }

    /// Whatever was found is told, once. What was already waiting is not said again.
    func report(_ new: [Finding]) {
        let cases = Guardian.cases(new)
        guard let worst = cases.first else { return }
        let threats = cases.count { $0.main.level == .malware }
        let text = "Nothing was moved. Open Security to decide what to do."
        if threats > 0 {
            raise?(.urgent, threats == 1 ? "The scan found a threat" : "The scan found \(threats) threats", text)
        } else {
            raise?(.warning, cases.count == 1 ? "The scan found something to look at" : "The scan found \(cases.count) things to look at", worst.main.name + ". " + text)
        }
    }
}
