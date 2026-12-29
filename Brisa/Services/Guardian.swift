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

    static func finding(_ path: String, whole: Bool) -> Finding? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        switch verdict(path, whole: whole) {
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
    private(set) var shields = [Shield: Bool]()
    var problem: String?

    private let home: String
    private let isolated: Bool
    private var flag = OSAllocatedUnfairLock(initialState: false)
    private var tool: Task<Command.Answer, Never>?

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
        guard !loaded else { return }
        let home = home
        let isolated = isolated
        let (library, clam, openers) = await Task.detached(priority: .userInitiated) {
            (
                Self.load(), ClamAV.places.first { FileManager.default.isExecutableFile(atPath: $0) },
                Self.openers(home: home, isolated: isolated)
            )
        }.value
        self.library = library
        self.clam = clam
        self.openers = openers
        loaded = true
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
    nonisolated static func load() -> Library? {
        let bundles = ["/private/var/protected/xprotect/XProtect.bundle", "/Library/Apple/System/Library/CoreServices/XProtect.bundle"]
        for bundle in bundles {
            guard let data = FileManager.default.contents(atPath: bundle + "/Contents/Resources/XProtect.yara") else { continue }
            let rules = MalwareRules(String(decoding: data, as: UTF8.self))
            guard rules.count > 0 else { continue }
            let info = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")
            return Library(rules: rules, version: info?["CFBundleShortVersionString"] as? String)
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
            let roots = places().filter { FileManager.default.fileExists(atPath: $0) }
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
            let signatures = await Task.detached(priority: .utility) {
                Self.apps(in: roots).compactMap { flag.withLock { $0 } ? nil : SignatureCheck.finding($0, whole: whole) }
            }.value
            findings = Self.merge(signatures, mode == .chosen ? [] : openers.compactMap(Self.suspicion))
            stage = "Looking for malware"
            await look(in: roots, skip: partial ? Self.guarded(home) : [], library.rules, flag)
            await open(roots, library.rules, flag)
            if let clam, mode == .chosen, !flag.withLock({ $0 }) { await ask(clam, roots) }
            stopped = flag.withLock { $0 }
            finished = Date()
            if !stopped && mode != .chosen {
                last = Last(date: Date(), found: findings.count, full: mode == .full)
                if !isolated { UserDefaults.standard.set(try? JSONEncoder().encode(last), forKey: Self.key) }
            }
        }
    }

    /// Reads every file of the folders and adds what it finds to what is already known.
    private func look(
        in roots: [String], skip: [String], _ rules: MalwareRules, _ flag: OSAllocatedUnfairLock<Bool>,
        named: @escaping @Sendable (Finding) -> Finding = { $0 }
    ) async {
        let before = (count, findings)
        let id = started
        let result = await Task.detached(priority: .utility) {
            MalwareScan.run(
                roots, rules: rules, hasher: { Self.digest($0, $1) }, skip: skip, stop: { flag.withLock { $0 } },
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
        let home = home
        let chosen = mode == .chosen
        let list = await Task.detached(priority: .utility) { Self.parcels(chosen ? roots : ["\(home)/Downloads", "\(home)/Desktop"]) }.value
        for (path, parcel) in list where !flag.withLock({ $0 }) {
            let name = (path as NSString).lastPathComponent
            stage = "Opening \(name)"
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Brisa-scan-" + UUID().uuidString).path
            guard let inside = await unpack(path, parcel, into: folder) else {
                await clear(folder, parcel)
                count.unread += 1
                continue
            }
            opened += 1
            let named: @Sendable (Finding) -> Finding = { finding in
                let place = finding.path.replacingOccurrences(of: inside + "/", with: "")
                return Finding(path: path, name: finding.name, level: finding.level, reason: finding.reason + " Inside, in \(place).")
            }
            let apps = await Task.detached(priority: .utility) { Self.apps(under: inside).compactMap { SignatureCheck.finding($0, whole: false) } }.value
            findings = Self.merge(findings, apps.map(named))
            await look(in: [inside], skip: [], rules, flag, named: named)
            await clear(folder, parcel)
        }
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
            let list = await use("/usr/bin/bsdtar", ["-tvf", path])
            guard list.status == 0, Parcel.fits(list.out, room: Int64(room)),
                (try? fm.createDirectory(atPath: inside, withIntermediateDirectories: false)) != nil
            else { return nil }
            let answer = await use("/usr/bin/bsdtar", ["-xf", path, "-C", inside, "--no-same-permissions", "--no-same-owner"])
            guard answer.status == 0 else { return nil }
        case .installer:
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
            // Installers compress to about a third. There has to be room for much more.
            guard size * 10 < Int64(room) else { return nil }
            guard await use("/usr/sbin/pkgutil", ["--expand-full", path, inside]).status == 0 else { return nil }
        case .image:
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
        }
        return inside
    }

    private func clear(_ folder: String, _ parcel: Parcel) async {
        if parcel == .image, FileManager.default.fileExists(atPath: folder + "/inside") {
            _ = await Command.run("/usr/bin/hdiutil", ["detach", folder + "/inside", "-force"])
        }
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            // Never into an image that is still open: it is of the person.
            let device = { (path: String) in try? fm.attributesOfItem(atPath: path)[.systemNumber] as? Int }
            guard device(folder + "/inside") == nil || device(folder + "/inside") == device(folder) else { return }
            try? fm.removeItem(atPath: folder)
        }.value
    }

    private nonisolated static func parcels(_ roots: [String]) -> [(String, Parcel)] {
        let fm = FileManager.default
        var result = [(String, Parcel)]()
        func add(_ path: String) {
            guard let parcel = Parcel(path), let values = try? fm.attributesOfItem(atPath: path),
                values[.type] as? FileAttributeType == .typeRegular, let size = values[.size] as? Int64, size > 0, size <= Parcel.largest
            else { return }
            result.append((path, parcel))
        }
        for root in roots {
            var folder: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &folder) else { continue }
            if !folder.boolValue {
                add(root)
                continue
            }
            // Files inside an app came with it, signed.
            guard !root.hasSuffix(".app"), let list = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
            else { continue }
            while let item = list.nextObject() as? URL, result.count < 500 { add(item.path) }
        }
        return result
    }

    private nonisolated static func apps(under folder: String) -> [String] {
        guard let list = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
        else { return [] }
        var result = [String]()
        while let item = list.nextObject() as? URL, result.count < 50 { if item.pathExtension == "app" { result.append(item.path) } }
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
            if let failure { problem = failure } else { findings.removeAll { Self.target($0) == target } }
        }
    }
}
