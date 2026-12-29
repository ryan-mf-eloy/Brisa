import AppKit
import BrisaCore
import CryptoKit
import Observation
import Security
import os

/// An item that macOS opens by itself, with what its signature says.
struct OpenerState: Sendable, Identifiable {
    enum Signature: Sendable { case signed, unsigned, gone, unknown }
    let opener: Opener
    let signature: Signature
    var id: String { opener.id }
}

/// Reads signatures the way macOS does, without asking anything to the internet.
enum SignatureCheck {
    enum Verdict: Sendable, Equatable { case good, unsigned, changed, revoked, unknown }

    /// - Parameter whole: also compares every file of the app. Slow for the large ones.
    static func verdict(_ path: String, whole: Bool = false) -> Verdict {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return .unknown
        }
        // Every processor the program was made for, and not only the one of this Mac.
        let flags = kSecCSCheckAllArchitectures | (whole ? kSecCSCheckNestedCode : kSecCSDoNotValidateResources)
        switch SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), nil) {
        case errSecSuccess: return .good
        case errSecCSUnsigned: return .unsigned
        case errSecCSSignatureFailed, errSecCSSignatureInvalid, errSecCSBadResource, errSecCSResourcesInvalid: return .changed
        case OSStatus(CSSMERR_TP_CERT_REVOKED): return .revoked
        default: return .unknown
        }
    }

    static func finding(_ path: String, _ verdict: Verdict) -> Finding? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        switch verdict {
        case .good, .unknown: return nil
        case .unsigned:
            return Finding(path: path, name: name, level: .suspicious, reason: "Not signed, so nobody answers for it.")
        case .changed:
            return Finding(path: path, name: name, level: .suspicious, reason: "Changed after its maker signed it.")
        case .revoked:
            return Finding(path: path, name: name, level: .malware, reason: "Apple cancelled the signature of its maker.")
        }
    }
}

/// Looks for known malware with the rules Apple keeps on this Mac, checks who signed each app and, when the person has
/// it, asks ClamAV too. It only reads, sends nothing, and moves nothing by itself.
@MainActor @Observable final class Guardian {
    enum Mode: Sendable { case quick, full, chosen }
    struct Library: Sendable {
        let rules: MalwareRules
        let version: String?
        let path: String
        let date: Date?
    }
    struct Last: Codable, Sendable {
        let date: Date
        let found: Int
        let full: Bool
    }
    static let key = "lastMalwareScan"
    private(set) var library: Library?
    private(set) var loaded = false
    private(set) var clam: String?
    private(set) var openers = [OpenerState]()
    private(set) var last: Last?

    private(set) var busy = false
    private(set) var stopping = false
    private(set) var stopped = false
    private(set) var mode = Mode.quick
    private(set) var targets = [String]()
    private(set) var count = ScanCount()
    private(set) var stage = ""
    private(set) var started = Date()
    private(set) var finished: Date?
    private(set) var findings = [Finding]()
    private(set) var usedClam = false
    /// Folders macOS would ask about one by one were left out, because full access is off.
    private(set) var partial = false
    private(set) var opened = 0
    /// Apps with a good signature, and the ones whose signature macOS could not tell.
    private(set) var signed = 0
    private(set) var untold = 0
    private(set) var shields = [Shield: Bool]()
    var problem: String?

    private let home: String
    private let isolated: Bool
    private var flag = OSAllocatedUnfairLock(initialState: false)
    private var tool: Task<Command.Answer, Never>?
    /// Folders in use now, to close and delete them even when Brisa quits in the middle.
    private var folders = [String]()

    init(home: String? = nil) {
        var folder = home
        #if DEBUG
            folder = folder ?? ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        isolated = folder != nil
        self.home = folder ?? FileManager.default.homeDirectoryForCurrentUser.path
        if !isolated, let data = UserDefaults.standard.data(forKey: Self.key) {
            last = try? JSONDecoder().decode(Last.self, from: data)
        }
    }

    // MARK: What it knows

    func prepare() async {
        // Brisa stays open for weeks. The rules are read again when macOS updates them, and the rest every time.
        let home = home
        let isolated = isolated
        let known = library
        let first = !loaded
        let (library, clam, openers) = await Task.detached(priority: .userInitiated) {
            if first { Self.sweep() }
            return (
                Self.load(known), ClamAV.places.first { FileManager.default.isExecutableFile(atPath: $0) },
                Self.openers(home: home, isolated: isolated)
            )
        }.value
        self.library = library
        self.clam = clam
        self.openers = openers
        loaded = true
    }

    /// What a scan that ended in the middle may have left, as after a power cut.
    private nonisolated static func sweep() {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.path
        for name in (try? fm.contentsOfDirectory(atPath: base)) ?? [] where name.hasPrefix("Brisa-scan-") {
            erase(base + "/" + name)
        }
    }

    /// Closes an image that is still open and deletes the folder, never the content of an image.
    private nonisolated static func erase(_ folder: String) {
        let fm = FileManager.default
        func device(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path)[.systemNumber]) as? Int }
        let inside = folder + "/inside"
        if let own = device(inside), own != device(folder) {
            _ = Command.wait("/usr/bin/hdiutil", ["detach", inside, "-force"])
            guard device(inside) == nil || device(inside) == device(folder) else { return }
        }
        // An archive may bring folders that do not let anything out.
        _ = Command.wait("/bin/chmod", ["-R", "u+rwX", folder])
        try? fm.removeItem(atPath: folder)
    }

    /// Before Brisa quits.
    func leave() {
        flag.withLock { $0 = true }
        tool?.cancel()
        folders.reversed().forEach(Self.erase)
    }

    /// Asks each tool of macOS whether its protection is on. None of them needs a password.
    func readShields() async {
        for shield in Shield.allCases {
            let answer = await Command.run(shield.command[0], Array(shield.command.dropFirst()))
            shields[shield] = shield.state(answer.out + answer.error)
        }
    }

    /// Short lines for the assistant, without names or places.
    var summary: [String] {
        var lines = [String]()
        if let last {
            lines.append(
                "Last \(last.full ? "full" : "quick") malware scan: \(Fmt.date(last.date)), "
                    + (last.found == 0 ? "nothing found" : "\(last.found) to look at"))
        } else {
            lines.append("No malware scan yet")
        }
        for shield in Shield.allCases { if let on = shields[shield] { lines.append("\(shield.rawValue): \(on ? "on" : "off")") } }
        return lines
    }

    /// macOS keeps two copies and updates the first one more often.
    nonisolated static func load(_ known: Library? = nil) -> Library? {
        let bundles = ["/private/var/protected/xprotect/XProtect.bundle", "/Library/Apple/System/Library/CoreServices/XProtect.bundle"]
        for bundle in bundles {
            let path = bundle + "/Contents/Resources/XProtect.yara"
            let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
            if let known, known.path == path, known.date == date { return known }
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            let rules = MalwareRules(String(decoding: data, as: UTF8.self))
            guard rules.count > 0 else { continue }
            let info = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")
            return Library(rules: rules, version: info?["CFBundleShortVersionString"] as? String, path: path, date: date)
        }
        return nil
    }

    private nonisolated static func startFolders(_ home: String, _ isolated: Bool) -> [String] {
        let own = home + "/Library/LaunchAgents"
        return isolated ? [own] : ["/Library/LaunchAgents", "/Library/LaunchDaemons", own]
    }

    private nonisolated static func openers(home: String, isolated: Bool) -> [OpenerState] {
        startFolders(home, isolated).flatMap { folder -> [OpenerState] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return names.filter { $0.hasSuffix(".plist") }.sorted().compactMap { name in
                let path = folder + "/" + name
                guard let object = NSDictionary(contentsOfFile: path) as? [String: Any], let opener = Opener(path: path, plist: object)
                else { return nil }
                guard let program = opener.program else { return OpenerState(opener: opener, signature: .unknown) }
                guard FileManager.default.fileExists(atPath: program) else { return OpenerState(opener: opener, signature: .gone) }
                let verdict = SignatureCheck.verdict(program)
                return OpenerState(opener: opener, signature: verdict == .good ? .signed : verdict == .unsigned ? .unsigned : .unknown)
            }
        }
    }

    // MARK: Scan

    func quick() {
        begin(.quick) { [self] in
            var places: [String] = isolated ? [] : ["/Applications", "/Library/PrivilegedHelperTools"]
            for folder in ["Applications", "Downloads", "Desktop"] { places.append("\(home)/\(folder)") }
            places.append(contentsOf: Self.startFolders(home, isolated))
            places.append(contentsOf: openers.compactMap(\.opener.program))
            return places
        }
    }

    /// - Parameter everything: with full access. Without it, macOS would interrupt the scan with a question for each
    ///   private folder, so those stay out and the result says it.
    func full(everything: Bool) {
        begin(.full, partial: !everything && !isolated) { [self] in
            isolated ? [home] : [home, "/Applications", "/Library", "/usr/local", "/opt", "/Users/Shared", "/private/tmp"]
        }
    }
    func check(_ paths: [String]) { begin(.chosen) { paths } }

    /// Folders with a permission of their own.
    private nonisolated static func guarded(_ home: String) -> [String] {
        let library = [
            "Accounts", "AppleMediaServices", "Autosave Information", "Biome", "Calendars", "Containers", "ContainerManager",
            "Cookies", "CoreFollowUp", "Daemon Containers", "DoNotDisturb", "DuetExpertCenter", "Group Containers", "HomeKit",
            "IdentityServices", "IntelligencePlatform", "Mail", "Messages", "Metadata/CoreSpotlight", "Mobile Documents",
            "PersonalizationPortrait", "Reminders", "Safari", "Sharing", "Shortcuts", "StatusKit", "Suggestions", "Trial",
            "Weather", "com.apple.aiml.instrumentation", "Application Support/AddressBook",
            "Application Support/CallHistoryDB", "Application Support/CallHistoryTransactions",
            "Application Support/com.apple.TCC", "Application Support/Knowledge", "Application Support/MobileSync",
            "Application Support/com.apple.sharedfilelist", "Caches/com.apple.Safari", "Caches/com.apple.HomeKit",
        ]
        return library.map { "\(home)/Library/\($0)" } + ["\(home)/.Trash", "\(home)/Pictures/Photos Library.photoslibrary"]
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Check"
        panel.message = "Choose apps, folders or files. Brisa only reads them."
        if panel.runModal() == .OK { check(panel.urls.map(\.path)) }
    }

    private func begin(_ mode: Mode, partial: Bool = false, _ places: @escaping @MainActor () -> [String]) {
        guard !busy else { return }
        reset()
        busy = true
        self.mode = mode
        self.partial = partial
        started = Date()
        stage = "Getting ready"
        let flag = OSAllocatedUnfairLock(initialState: false)
        self.flag = flag
        Task {
            await prepare()
            defer {
                busy = false
                stopping = false
            }
            let roots = places().filter { FileManager.default.fileExists(atPath: $0) }.map {
                // A link the person chose stands for what it shows.
                mode == .chosen ? Self.real($0) : $0
            }
            targets = roots
            guard !roots.isEmpty else {
                problem = "It is no longer here."
                return
            }
            guard let library else {
                problem = "The malware rules of macOS could not be read. Update macOS and try again."
                return
            }
            stage = "Checking who made each app"
            let whole = mode == .chosen
            await sign(whole: whole, flag) { whole ? roots.flatMap(Self.apps(under:)) : Self.apps(in: roots) }
            if !whole { findings = Self.merge(findings, openers.compactMap(Self.suspicion)) }
            stage = "Looking for malware"
            await look(in: roots, skip: partial ? Self.guarded(home) : [], library.rules, flag)
            await open(roots, library.rules, flag)
            if let clam, mode == .chosen, !flag.withLock({ $0 }) { await ask(clam, roots) }
            stopped = flag.withLock { $0 }
            finished = Date()
            if !stopped && mode != .chosen { keep() }
        }
    }

    /// What the start screen and the assistant say later.
    private func keep() {
        last = Last(date: finished ?? Date(), found: findings.count, full: mode == .full)
        if !isolated { UserDefaults.standard.set(try? JSONEncoder().encode(last), forKey: Self.key) }
    }

    /// The person waits for what they chose. A wide scan leaves the Mac free for other things.
    private var pace: TaskPriority { mode == .chosen ? .userInitiated : .utility }

    /// Asks who made each app, and keeps the answers that deserve a look.
    private func sign(
        whole: Bool, _ flag: OSAllocatedUnfairLock<Bool>, named: @escaping @Sendable (Finding) -> Finding = { $0 },
        _ apps: @escaping @Sendable () -> [String]
    ) async {
        let result = await Task.detached(priority: pace) { () -> (good: Int, untold: Int, found: [Finding]) in
            var good = 0
            var untold = 0
            var found = [Finding]()
            for app in apps() where !flag.withLock({ $0 }) {
                let verdict = SignatureCheck.verdict(app, whole: whole)
                if verdict == .good { good += 1 }
                if verdict == .unknown { untold += 1 }
                if let finding = SignatureCheck.finding(app, verdict) { found.append(named(finding)) }
            }
            return (good, untold, found)
        }.value
        signed += result.good
        untold += result.untold
        findings = Self.merge(findings, result.found)
    }

    /// Reads every file of the folders and adds what it finds to what is already known.
    private func look(
        in roots: [String], skip: [String], _ rules: MalwareRules, _ flag: OSAllocatedUnfairLock<Bool>,
        named: @escaping @Sendable (Finding) -> Finding = { $0 }
    ) async {
        let before = (count, findings)
        let id = started
        // Pictures and texts inside an app came with it, and its signature already covers them.
        let everything = mode == .chosen && !roots.contains { $0.hasSuffix(".app") }
        let result = await Task.detached(priority: pace) {
            MalwareScan.run(
                roots, rules: rules, hasher: { Self.digest($0, $1) }, everything: everything, skip: skip, stop: { flag.withLock { $0 } },
                progress: { count, found in
                    Task { @MainActor [weak self] in
                        guard let self, self.busy, self.started == id, before.0.seen + count.seen >= self.count.seen else { return }
                        self.count = before.0.adding(count)
                        self.findings = Self.merge(before.1, found.map(named))
                    }
                })
        }.value
        count = before.0.adding(result.count)
        findings = Self.merge(before.1, result.findings.map(named))
    }

    // MARK: Files with others inside

    /// Archives, installers and disk images, each one in a folder of its own that goes away right after. What is found
    /// belongs to the file the person knows.
    private func open(_ roots: [String], _ rules: MalwareRules, _ flag: OSAllocatedUnfairLock<Bool>) async {
        let places = mode == .chosen ? roots : ["\(home)/Downloads", "\(home)/Desktop"]
        let (list, closed) = await Task.detached(priority: .utility) { Self.parcels(places) }.value
        count.unread += closed
        for (path, parcel) in list where !flag.withLock({ $0 }) {
            stage = "Opening \((path as NSString).lastPathComponent)"
            await open(path, parcel, rules, flag, depth: 0) { finding, place in
                Finding(path: path, name: finding.name, level: finding.level, reason: "\(finding.reason) Inside, in \(place).")
            }
        }
    }

    /// - Parameter named: gives a finding of the inside to the file outside, with the place where it was.
    private func open(
        _ path: String, _ parcel: Parcel, _ rules: MalwareRules, _ flag: OSAllocatedUnfairLock<Bool>, depth: Int,
        named: @escaping @Sendable (Finding, String) -> Finding
    ) async {
        // In the form without links, as every path of the scan.
        let folder = Self.real(FileManager.default.temporaryDirectory.path) + "/Brisa-scan-" + UUID().uuidString
        folders.append(folder)
        let inside = await unpack(path, parcel, into: folder)
        if let inside {
            opened += 1
            let place: @Sendable (Finding) -> Finding = { finding in
                named(finding, finding.path.hasPrefix(inside + "/") ? String(finding.path.dropFirst(inside.count + 1)) : finding.name)
            }
            await sign(whole: false, flag, named: place) { Self.apps(under: inside) }
            await look(in: [inside], skip: [], rules, flag, named: place)
            // An installer inside an image is how most apps arrive. Deeper than that stays closed, and is told.
            let (more, closed) = await Task.detached(priority: .utility) { Self.parcels([inside]) }.value
            count.unread += closed + (depth > 0 ? more.count : 0)
            if depth == 0 {
                for (item, kind) in more where !flag.withLock({ $0 }) {
                    let outer = String(item.dropFirst(inside.count + 1))
                    await open(item, kind, rules, flag, depth: 1) { finding, place in named(finding, "\(outer), \(place)") }
                }
            }
        } else if !flag.withLock({ $0 }) {
            count.unread += 1
        }
        await Task.detached(priority: .utility) { Self.erase(folder) }.value
        folders.removeAll { $0 == folder }
    }

    /// The path without any link. Foundation has a function for this that puts back the link of /tmp and /var.
    private nonisolated static func real(_ path: String) -> String {
        guard let result = realpath(path, nil) else { return path }
        defer { free(result) }
        return String(cString: result)
    }

    private func use(_ program: String, _ arguments: [String], input: String? = nil) async -> Command.Answer {
        let task = Task { await Command.run(program, arguments, input: input) }
        tool = task
        defer { tool = nil }
        return await task.value
    }

    /// Nothing inside is ever run. The tools of macOS refuse paths that would leave the folder.
    private func unpack(_ path: String, _ parcel: Parcel, into folder: String) async -> String? {
        let fm = FileManager.default
        guard (try? fm.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        let inside = folder + "/inside"
        let room = (try? URL(fileURLWithPath: folder).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity ?? 0
        switch parcel {
        case .archive:
            let list = await use("/usr/bin/bsdtar", Parcel.listing + [path])
            guard list.status == 0, Parcel.fits(list.out, room: Int64(room)),
                (try? fm.createDirectory(atPath: inside, withIntermediateDirectories: false)) != nil
            else { return nil }
            guard await use("/usr/bin/bsdtar", ["-xf", path, "-C", inside]).status == 0 else { return nil }
        case .installer:
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
            // Installers compress to about a third. There has to be room for much more.
            guard size * 10 < Int64(room) else { return nil }
            guard await use("/usr/sbin/pkgutil", ["--expand-full", path, inside]).status == 0 else { return nil }
        case .image:
            // Already open by the person: it is read where it is, and stays open.
            let open = await use("/usr/bin/hdiutil", ["info", "-plist"])
            if let place = Parcel.mounted(path, Data(open.out.utf8)) { return place }
            // One with a password would open a question of macOS in the middle of the scan.
            let locked = await use("/usr/bin/hdiutil", ["isencrypted", path])
            guard !(locked.out + locked.error).lowercased().contains("encrypted: yes"),
                (try? fm.createDirectory(atPath: inside, withIntermediateDirectories: false)) != nil
            else { return nil }
            // Some images ask to accept a licence before they open.
            let answer = await use(
                "/usr/bin/hdiutil", ["attach", path, "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountpoint", inside],
                input: "Y\n")
            guard answer.status == 0 else { return nil }
            // An empty folder is not a clean image.
            func device(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path)[.systemNumber]) as? Int }
            guard device(inside) != device(folder) else { return nil }
        }
        return inside
    }

    /// The parcels of the folders, and how many are too large to open.
    private nonisolated static func parcels(_ roots: [String]) -> (list: [(String, Parcel)], closed: Int) {
        let fm = FileManager.default
        var result = [(String, Parcel)]()
        var closed = 0
        func add(_ path: String) {
            guard let parcel = Parcel(path), let values = try? fm.attributesOfItem(atPath: path),
                values[.type] as? FileAttributeType == .typeRegular, let size = values[.size] as? Int64, size > 0
            else { return }
            if size > Parcel.largest || result.count >= 500 { closed += 1 } else { result.append((path, parcel)) }
        }
        for root in roots {
            var folder: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &folder) else { continue }
            if !folder.boolValue {
                add(root)
                continue
            }
            // Files inside an app came with it, signed.
            guard !root.hasSuffix(".app"),
                let list = fm.enumerator(
                    at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
            else { continue }
            while let item = list.nextObject() as? URL { add(item.path) }
        }
        return (result, closed)
    }

    /// Every app of a folder, at any depth, or the app itself.
    private nonisolated static func apps(under folder: String) -> [String] {
        if folder.hasSuffix(".app") { return [folder] }
        guard let list = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
        else { return [] }
        var result = [String]()
        while let item = list.nextObject() as? URL, result.count < 300 { if item.pathExtension == "app" { result.append(item.path) } }
        return result
    }

    // MARK: ClamAV

    private func ask(_ program: String, _ roots: [String]) async {
        stage = "Asking ClamAV"
        let answer = await use(program, ["--recursive", "--infected", "--no-summary", "--"] + roots)
        // 0 means clean and 1 means found. With anything else it could not finish.
        guard answer.status == 0 || answer.status == 1 else {
            if !flag.withLock({ $0 }) { problem = "ClamAV did not finish. Its list of viruses may need an update, with freshclam." }
            return
        }
        usedClam = true
        findings = Self.merge(findings, answer.out.split(separator: "\n").compactMap { ClamAV.finding(String($0)) })
    }

    func stop() {
        guard busy else { return }
        stopping = true
        flag.withLock { $0 = true }
        tool?.cancel()
    }

    func reset() {
        guard !busy else { return }
        findings = []
        count = ScanCount()
        finished = nil
        stopped = false
        problem = nil
        usedClam = false
        partial = false
        opened = 0
        signed = 0
        untold = 0
        targets = []
    }

    private nonisolated static func merge(_ a: [Finding], _ b: [Finding]) -> [Finding] {
        var seen = Set<String>()
        return (a + b).filter { seen.insert($0.id).inserted }.sorted { $0.level == $1.level ? $0.path < $1.path : $0.level < $1.level }
    }

    /// Apps up to two levels down, where installers put them.
    private nonisolated static func apps(in roots: [String]) -> [String] {
        func inside(_ folder: String, _ depth: Int) -> [String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            return names.flatMap { name -> [String] in
                let path = folder + "/" + name
                if name.hasSuffix(".app") { return [path] }
                guard depth > 0, !name.hasPrefix("."), (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
                else { return [] }
                return inside(path, depth - 1)
            }
        }
        var seen = Set<String>()
        return roots.flatMap { root -> [String] in
            if root.hasSuffix(".app") { return [root] }
            return ["Applications", "Downloads", "Desktop"].contains((root as NSString).lastPathComponent) ? inside(root, 1) : []
        }.filter { seen.insert($0).inserted }
    }

    private nonisolated static func suspicion(_ item: OpenerState) -> Finding? {
        guard let program = item.opener.program, item.signature != .gone else { return nil }
        let hidden = program.hasPrefix("/private/tmp/") || program.hasPrefix("/tmp/") || program.hasPrefix("/Users/Shared/")
            || program.split(separator: "/").contains { $0.hasPrefix(".") }
        guard hidden || item.signature == .unsigned else { return nil }
        return Finding(
            path: item.opener.id, name: item.opener.label, level: .suspicious,
            reason: hidden ? "Opens by itself, from a folder where apps do not live." : "Opens by itself and is not signed.")
    }

    private nonisolated static func digest(_ kind: MalwareRules.Digest, _ data: UnsafeRawBufferPointer) -> String {
        func text(_ bytes: some Sequence<UInt8>) -> String {
            let digits = Array("0123456789abcdef")
            var result = ""
            for byte in bytes {
                result.append(digits[Int(byte >> 4)])
                result.append(digits[Int(byte & 15)])
            }
            return result
        }
        switch kind {
        case .sha1:
            var hash = Insecure.SHA1()
            hash.update(bufferPointer: data)
            return text(hash.finalize())
        case .sha256:
            var hash = SHA256()
            hash.update(bufferPointer: data)
            return text(hash.finalize())
        }
    }

    // MARK: After the scan

    /// Taking one file out of an app would only break it, so the whole app goes.
    nonisolated static func target(_ finding: Finding) -> String {
        var path = ""
        for part in finding.path.split(separator: "/") {
            path += "/" + part
            if part.hasSuffix(".app") { return path }
        }
        return finding.path
    }

    func remove(_ finding: Finding) {
        let target = Self.target(finding)
        guard Scope.valid(target), !["/System", "/bin", "/sbin", "/usr/bin", "/usr/lib", "/usr/sbin"].contains(where: { target == $0 || target.hasPrefix($0 + "/") }),
            target != Bundle.main.bundleURL.path
        else {
            problem = "macOS needs it, so it stays."
            return
        }
        problem = nil
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    _ = try Mover.move(URL(fileURLWithPath: target), elevated: true)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            if let failure {
                problem = failure
                return
            }
            findings.removeAll { Self.target($0) == target }
            if mode != .chosen { keep() }
            await prepare()
        }
    }
}
