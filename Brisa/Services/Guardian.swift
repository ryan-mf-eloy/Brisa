import AppKit
import BrisaCore
import CryptoKit
import Observation
import Security
import os

/// Reads signatures the way macOS does, without asking anything to the internet.
enum SignatureCheck {
    enum Verdict: Sendable, Equatable { case good, nameless, unsigned, changed, revoked, unknown }
    struct Identity: Sendable, Equatable {
        let verdict: Verdict
        let maker: Resident.Maker
    }

    static func verdict(_ path: String, whole: Bool = false) -> Verdict { identity(path, whole: whole).verdict }

    /// - Parameters:
    ///   - whole: also compares every file of the app. Slow for the large ones.
    ///   - list: makers and programs whose trust Apple took away.
    static func identity(_ path: String, whole: Bool = false, list: AppleList? = nil) -> Identity {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return Identity(verdict: .unknown, maker: .unknown)
        }
        // Every processor the program was made for, and not only the one of this Mac.
        let flags = kSecCSCheckAllArchitectures | (whole ? kSecCSCheckNestedCode : kSecCSDoNotValidateResources)
        switch SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), nil) {
        case errSecSuccess: break
        case errSecCSUnsigned: return Identity(verdict: .unsigned, maker: .nobody)
        case errSecCSSignatureFailed, errSecCSSignatureInvalid, errSecCSBadResource, errSecCSResourcesInvalid:
            return Identity(verdict: .changed, maker: .changed)
        case OSStatus(CSSMERR_TP_CERT_REVOKED): return Identity(verdict: .revoked, maker: .revoked)
        default: return Identity(verdict: .unknown, maker: .unknown)
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let info = info as? [String: Any]
        else { return Identity(verdict: .good, maker: .unknown) }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        if let list {
            var hashes = info[kSecCodeInfoCdHashes as String] as? [Data] ?? []
            if let hash = info[kSecCodeInfoUnique as String] as? Data { hashes.append(hash) }
            if team.map(list.teams.contains) == true || hashes.contains(where: { list.programs.contains(Data($0.prefix(20))) }) {
                return Identity(verdict: .revoked, maker: .revoked)
            }
        }
        if meets("anchor apple", code) { return Identity(verdict: .good, maker: .apple) }
        let chain = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        guard let leaf = chain.first, let name = SecCertificateCopySubjectSummary(leaf) as String? else {
            // Signed on somebody's Mac, without saying who it is.
            return Identity(verdict: .nameless, maker: .nobody)
        }
        guard meets("anchor apple generic", code) else { return Identity(verdict: .nameless, maker: .nobody) }
        return Identity(verdict: .good, maker: .known(maker(name, team)))
    }

    private static func meets(_ rule: String, _ code: SecStaticCode) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess
    }

    /// “Developer ID Application: Example Inc (ABCDE12345)” is Example Inc.
    static func maker(_ certificate: String, _ team: String?) -> String {
        if certificate.hasPrefix("Apple Mac OS Application Signing") { return "App Store" }
        var name = certificate
        if let cut = name.range(of: ": ") { name = String(name[cut.upperBound...]) }
        if let team, name.hasSuffix(" (\(team))") { name = String(name.dropLast(team.count + 3)) }
        return name
    }

    /// - Parameter fresh: it has just arrived, or the person asked about it. In a folder of apps that are in use, an app
    ///   without a signature is only worth knowing.
    static func finding(_ path: String, _ verdict: Verdict, fresh: Bool = true) -> Finding? {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        func finding(_ level: Finding.Level, _ harm: Harm, _ reason: String, _ evidence: String) -> Finding {
            Finding(path: path, name: name, level: level, reason: reason, source: .signature, harm: harm, evidence: [evidence] + Origin.read(path))
        }
        switch verdict {
        case .good, .unknown: return nil
        case .unsigned:
            return finding(fresh ? .suspicious : .notice, .unsigned, "Not signed, so nobody answers for it.", "It has no signature")
        case .nameless:
            return finding(.notice, .unsigned, "Signed without a name, so nobody answers for it.", "Its signature does not say who made it")
        case .changed:
            return finding(.suspicious, .changed, "Changed after its maker signed it.", "Its files are not the ones that were signed")
        case .revoked:
            return finding(.malware, .revoked, "Apple took the trust away from its maker.", "It is in the list of Apple of programs that must not open")
        }
    }
}

/// Where a file came from, as macOS writes it down when a browser or a message brings it.
enum Origin {
    static func read(_ path: String) -> [String] {
        var lines = [String]()
        if let data = attribute("com.apple.metadata:kMDItemWhereFroms", path),
            let places = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String]
        {
            let hosts = places.compactMap { URL(string: $0)?.host }.filter { !$0.isEmpty }
            if let first = hosts.first { lines.append("Came from \(first)" + (hosts.last.map { $0 != first ? ", by \($0)" : "" } ?? "")) }
        }
        if let data = attribute("com.apple.quarantine", path) {
            let parts = String(decoding: data, as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            if parts.count > 2, let seconds = Int64(parts[1], radix: 16), seconds > 0 {
                lines.append("Arrived on \(Fmt.date(Date(timeIntervalSince1970: Double(seconds))))" + (parts[2].isEmpty ? "" : " with \(parts[2])"))
            }
        }
        return lines
    }

    private static func attribute(_ name: String, _ path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0, size < 1_000_000 else { return nil }
        var data = Data(count: size)
        let got = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return got == size ? data : nil
    }
}

/// What Brisa knows about malware, from Apple and from its own rules.
struct Library: Sendable {
    let rules: MalwareRules
    let list: AppleList
    let version: String?
    let path: String
    let date: Date?
    /// Rules of Apple in use, with the ones of the older list, and the ones that could not be used.
    let count: Int
    let left: Int

    /// macOS keeps two copies and updates the first one more often.
    static let places = ["/private/var/protected/xprotect/XProtect.bundle", "/Library/Apple/System/Library/CoreServices/XProtect.bundle"]
    static func load(_ known: Library? = nil, from bundles: [String] = places) -> Library? {
        for bundle in bundles {
            let folder = bundle + "/Contents/Resources"
            let path = folder + "/XProtect.yara"
            let date = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
            if let known, known.path == path, known.date == date { return known }
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            let fm = FileManager.default
            let list = AppleList(
                list: fm.contents(atPath: folder + "/XProtect.plist"), meta: fm.contents(atPath: folder + "/XProtect.meta.plist"), database: folder + "/gk.db")
            let apple = String(decoding: data, as: UTF8.self)
            let rules = MalwareRules(Self.source(apple, list))
            let count = rules.count - OwnRules.count
            guard count > 0 else { continue }
            let info = NSDictionary(contentsOfFile: bundle + "/Contents/Info.plist")
            return Library(
                rules: rules, list: list, version: info?["CFBundleShortVersionString"] as? String, path: path, date: date, count: count,
                left: rules.skipped + list.left)
        }
        return nil
    }
    private static func source(_ apple: String, _ list: AppleList) -> String { [apple, list.rules, OwnRules.source].joined(separator: "\n") }
}

// MARK: One check

/// One check from the beginning to the end, without anything of the interface. The screen and the live protection use the
/// same one. It only reads, sends nothing, and moves nothing.
final class Examiner: Sendable {
    struct Report: Sendable, Equatable {
        var count = ScanCount()
        var findings = [Finding]()
        /// Files with others inside that were opened.
        var opened = 0
        /// Apps with a good signature, and the ones whose signature macOS could not tell.
        var signed = 0
        var untold = 0
        /// Found, and left out because the person trusts them.
        var trusted = 0
        /// It took too long and stopped before the end.
        var late = false
        /// Images that wait until the person opens them.
        var waiting = [String]()
    }
    struct Order: Sendable {
        var roots: [String]
        var skip = [String]()
        /// Where archives, installers and images are opened.
        var parcels: [String]
        /// Compares every file of each app with its signature.
        var whole = false
        /// Also pictures, video and large documents.
        var everything = false
        /// What arrived now, or what the person asked about.
        var fresh = false
        var priority = TaskPriority.utility
        var limit: Double?
        /// Opening an image makes macOS itself read what a stranger wrote. That happens only when the person asks for it or
        /// has already opened the image.
        var images = true
    }
    private struct State: Sendable {
        var stopped = false
        var report = Report()
        /// Folders in use now, to close and delete them even when Brisa quits in the middle.
        var folders = [String]()
        var tool: Task<Command.Answer, Never>?
        var began: Date?
        var deadline: Date?
    }

    private let library: Library
    private let memory: ScanMemory?
    private let ledger: Ledger
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ library: Library, memory: ScanMemory? = nil, ledger: Ledger = Ledger()) {
        self.library = library
        self.memory = memory
        self.ledger = ledger
    }

    var report: Report { state.withLock { $0.report } }
    var stopped: Bool { state.withLock { $0.stopped } }

    func stop() {
        let tool = state.withLock { state -> Task<Command.Answer, Never>? in
            state.stopped = true
            return state.tool
        }
        tool?.cancel()
    }

    /// Before Brisa quits.
    func leave() {
        stop()
        state.withLock { $0.folders }.reversed().forEach(Self.erase)
    }

    /// Asked between files. A check of something that arrived does not go on for ever.
    private func over() -> Bool {
        state.withLock { state in
            if let deadline = state.deadline, !state.stopped, Date() > deadline {
                state.stopped = true
                state.report.late = true
                state.report.count.miss("The rest of it, after \(Int(deadline.timeIntervalSince(state.began ?? deadline) / 60)) minutes")
            }
            return state.stopped
        }
    }

    typealias Named = @Sendable (Finding) -> Finding

    /// Keeps what was found, except what the person trusts as it is now.
    private func add(_ findings: [Finding]) {
        guard !findings.isEmpty else { return }
        let known = findings.map { finding in ledger.trusts(finding, mark: Self.mark) }
        state.withLock { state in
            for (finding, trusted) in zip(findings, known) where !state.report.findings.contains(where: { $0.id == finding.id }) {
                if trusted { state.report.trusted += 1 } else { state.report.findings.append(finding) }
            }
            state.report.findings.sort { $0.level == $1.level ? $0.path < $1.path : $0.level < $1.level }
        }
    }

    func run(_ order: Order, stage: @escaping @Sendable (String) -> Void = { _ in }, progress: @escaping @Sendable (Report) -> Void = { _ in }) async -> Report {
        if let limit = order.limit {
            state.withLock { state in
                state.began = Date()
                state.deadline = Date().addingTimeInterval(limit)
            }
        }
        stage("Checking who made each app")
        await sign(order) { order.fresh ? order.roots.flatMap { Self.apps(under: $0) } : Self.apps(in: order.roots) }
        progress(report)
        stage("Looking for malware")
        await look(order, order.roots, order.skip, progress: progress)
        let (list, closed) = await Task.detached(priority: order.priority) { Self.parcels(order.parcels, skip: order.skip) }.value
        state.withLock { state in closed.forEach { state.report.count.miss($0) } }
        for (path, parcel) in list where !over() {
            if let memory, memory.knows(parcel: path) {
                state.withLock { $0.report.count.same += 1 }
                continue
            }
            if parcel == .image, !order.images, await place(path) == nil {
                state.withLock { $0.report.waiting.append(path) }
                continue
            }
            stage("Opening \((path as NSString).lastPathComponent)")
            let before = (report, ScanMemory.Before(path))
            var used = Parcel.Allowance()
            await open(path, parcel, order, depth: 1, &used, progress: progress) { finding, place in finding.inside(path, place) }
            let after = report
            // Remembered only when everything inside was read and nothing was found.
            if after.findings == before.0.findings, after.count.unread == before.0.count.unread, after.trusted == before.0.trusted, !stopped {
                memory?.keep(parcel: path, before.1)
            }
            progress(after)
        }
        return report
    }

    /// Asks who made each app, and keeps the answers that deserve a look.
    private func sign(_ order: Order, named: @escaping Named = { $0 }, _ apps: @escaping @Sendable () -> [String]) async {
        await Task.detached(priority: order.priority) { [self] in
            for app in apps() where !over() {
                let identity = SignatureCheck.identity(app, whole: order.whole, list: library.list)
                state.withLock { state in
                    if identity.verdict == .good || identity.verdict == .nameless { state.report.signed += 1 }
                    if identity.verdict == .unknown { state.report.untold += 1 }
                }
                let near = ["/Downloads/", "/Desktop/"].contains(where: app.contains)
                if let finding = SignatureCheck.finding(app, identity.verdict, fresh: order.fresh || near) { add([named(finding)]) }
                add(refused(app).map(named))
            }
        }.value
    }

    /// Extensions of Safari that Apple refuses, inside an app.
    private func refused(_ app: String) -> [Finding] {
        guard !library.list.extensions.isEmpty else { return [] }
        let folder = app + "/Contents/PlugIns"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".appex") }.compactMap { name in
            let info = NSDictionary(contentsOfFile: "\(folder)/\(name)/Contents/Info.plist")
            guard let id = info?["CFBundleIdentifier"] as? String, library.list.extensions.contains(id.lowercased()) else { return nil }
            return Finding(
                path: "\(folder)/\(name)", name: name, level: .malware, reason: "An extension of the browser that Apple refuses.", source: .apple, harm: .adware,
                evidence: ["Its name is \(id)"])
        }
    }

    /// Reads every file of the folders.
    private func look(
        _ order: Order, _ roots: [String], _ skip: [String], progress: @escaping @Sendable (Report) -> Void, memory: Bool = true,
        place: @escaping @Sendable (String) -> String = { $0 }, named: @escaping Named = { $0 }
    ) async {
        let before = report
        let result = await Task.detached(priority: order.priority) { [self] in
            MalwareScan.run(
                roots, rules: library.rules, hasher: { Self.digest($0, $1) }, everything: order.everything, skip: skip, memory: memory ? self.memory : nil,
                stop: { self.over() },
                progress: { count, found in
                    var now = before
                    now.count = before.count.adding(count)
                    now.findings += found.map(named)
                    progress(now)
                })
        }.value
        state.withLock { state in
            var part = result.count
            part.closed = part.closed.map(place)
            state.report.count = state.report.count.adding(part)
        }
        await Task.detached(priority: order.priority) { [self] in add(result.findings.map(named)) }.value
    }

    // MARK: Files with others inside

    /// Archives, installers and disk images, each one in a folder of its own that goes away right after. What is found
    /// belongs to the file the person knows.
    /// - Parameters:
    ///   - used: what the file outside already took, with everything inside it. All of them share one limit.
    ///   - named: gives a finding of the inside to the file outside, with the place where it was.
    private func open(
        _ path: String, _ parcel: Parcel, _ order: Order, depth: Int, _ used: inout Parcel.Allowance, progress: @escaping @Sendable (Report) -> Void,
        named: @escaping @Sendable (Finding, String) -> Finding
    ) async {
        // In the form without links, as every path of the scan.
        let folder = Self.real(FileManager.default.temporaryDirectory.path) + "/Brisa-scan-" + UUID().uuidString
        state.withLock { $0.folders.append(folder) }
        used.parcels += 1
        if let inside = await unpack(path, parcel, into: folder, &used) {
            state.withLock { $0.report.opened += 1 }
            let place: Named = { finding in
                named(finding, finding.path.hasPrefix(inside + "/") ? String(finding.path.dropFirst(inside.count + 1)) : finding.name)
            }
            await sign(order, named: place) { Self.apps(under: inside) }
            let outside: @Sendable (String) -> String = { item in item.hasPrefix(inside) ? "\(path), \(item.dropFirst(inside.count + 1))" : item }
            await look(order, [inside], [], progress: progress, memory: false, place: outside, named: place)
            // An installer inside an image is how most apps arrive. What goes on for ever stays closed, and is told.
            let (more, closed) = await Task.detached(priority: order.priority) { Self.parcels([inside]) }.value
            state.withLock { state in closed.forEach { state.report.count.miss(outside($0)) } }
            for (item, kind) in more where !over() {
                guard depth < Parcel.deepest, used.parcels < Parcel.mostInside, order.images || kind != .image else {
                    state.withLock { $0.report.count.miss(outside(item)) }
                    continue
                }
                let outer = String(item.dropFirst(inside.count + 1))
                await open(item, kind, order, depth: depth + 1, &used, progress: progress) { finding, place in named(finding, "\(outer), \(place)") }
            }
        } else if !stopped {
            state.withLock { $0.report.count.miss(depth == 1 ? path : (path as NSString).lastPathComponent + ", inside another file") }
        }
        await Task.detached(priority: order.priority) { Self.erase(folder) }.value
        state.withLock { $0.folders.removeAll { $0 == folder } }
    }

    /// The path without any link. Foundation has a function for this that puts back the link of /tmp and /var.
    static func real(_ path: String) -> String {
        guard let result = realpath(path, nil) else { return path }
        defer { free(result) }
        return String(cString: result)
    }

    private static func space(_ folder: String) -> Int64 {
        var info = statfs()
        guard statfs(folder, &info) == 0 else { return 0 }
        return Int64(clamping: UInt64(info.f_bavail) * UInt64(info.f_bsize))
    }

    /// Where an image is open now.
    private func place(_ path: String) async -> String? {
        Parcel.mounted(path, Data(await use("/usr/bin/hdiutil", ["info", "-plist"]).out.utf8))
    }

    /// A tool that reads what a stranger wrote gets only one folder to write in, no network and no other program.
    private func closed(_ program: String, _ arguments: [String], folder: String, lines: Int? = nil) async -> Command.Answer {
        let guardian = "/usr/bin/sandbox-exec"
        guard FileManager.default.isExecutableFile(atPath: guardian) else {
            return await use(program, arguments, watching: folder, lines: lines)
        }
        let rules = """
            (version 1) (allow default) (deny network*) (deny file-write*) (deny process-exec*)
            (allow process-exec* (literal (param "TOOL"))) (allow file-write* (subpath (param "FOLDER")) (subpath "/dev"))
            """
        return await use(guardian, ["-D", "TOOL=" + program, "-D", "FOLDER=" + folder, "-p", rules, program] + arguments, watching: folder, lines: lines)
    }

    /// - Parameters:
    ///   - watching: the folder that the tool fills. A file that lies about its size is stopped on the way.
    ///   - lines: how many lines of answer are enough.
    private func use(_ program: String, _ arguments: [String], input: String? = nil, watching: String? = nil, lines: Int? = nil) async -> Command.Answer {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let running = OSAllocatedUnfairLock<Task<Command.Answer, Never>?>(initialState: nil)
        var line: (@Sendable (String) -> Void)?
        if let lines {
            line = { _ in
                let now = count.withLock { count -> Int in
                    count += 1
                    return count
                }
                if now > lines { running.withLock { $0 }?.cancel() }
            }
        }
        let task = Task { [line] in await Command.run(program, arguments, input: input, line: line) }
        running.withLock { $0 = task }
        let late = state.withLock { state -> Bool in
            state.tool = task
            return state.stopped
        }
        if late { task.cancel() }
        let start = watching.map(Self.space)
        let guardTask = Task { [self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                if Task.isCancelled { return }
                if over() { return task.cancel() }
                if let watching, let start {
                    let now = Self.space(watching)
                    if start - now > Parcel.mostBytes || now < 1_000_000_000 { return task.cancel() }
                }
            }
        }
        defer {
            guardTask.cancel()
            state.withLock { $0.tool = nil }
        }
        return await task.value
    }

    /// Nothing inside is ever run. The tools of macOS refuse paths that would leave the folder.
    private func unpack(_ path: String, _ parcel: Parcel, into folder: String, _ used: inout Parcel.Allowance) async -> String? {
        let fm = FileManager.default
        guard (try? fm.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        let inside = folder + "/inside"
        let room = Self.space(folder)
        switch parcel {
        case .archive:
            let list = await closed("/usr/bin/bsdtar", Parcel.listing + [path], folder: folder, lines: Parcel.mostFiles)
            guard list.status == 0, Parcel.fits(list.out, room: room, used: used), let size = Parcel.measure(list.out),
                (try? fm.createDirectory(atPath: inside, withIntermediateDirectories: false)) != nil
            else { return nil }
            used.files += size.files
            used.bytes += size.bytes
            guard await closed("/usr/bin/bsdtar", ["-xf", path, "-C", inside], folder: folder).status == 0 else { return nil }
        case .installer:
            let size = (try? fm.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
            // Installers compress to about a third. There has to be room for much more.
            guard size * 10 < room, used.bytes < Parcel.mostBytes else { return nil }
            guard await closed("/usr/sbin/pkgutil", ["--expand-full", path, inside], folder: folder).status == 0 else { return nil }
            used.bytes += max(0, room - Self.space(folder))
        case .image:
            // Already open by the person: it is read where it is, and stays open.
            if let place = await place(path) { return place }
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

    /// The parcels of the folders, and how many stay closed for being too large or of a kind that nothing here opens.
    private static func parcels(_ roots: [String], skip: [String] = []) -> (list: [(String, Parcel)], closed: [String]) {
        let fm = FileManager.default
        var result = [(String, Parcel)]()
        var closed = [String]()
        func head(_ path: String) -> [UInt8] {
            let handle = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard handle >= 0 else { return [] }
            defer { close(handle) }
            var bytes = [UInt8](repeating: 0, count: 4)
            let got = pread(handle, &bytes, 4, 0)
            return Array(bytes.prefix(max(0, got)))
        }
        func add(_ path: String) {
            let kind = (path as NSString).pathExtension.lowercased()
            // The first bytes are looked at only where the name says nothing.
            let quiet = kind.isEmpty || kind.count > 5 || ["dat", "bin", "file", "msi", "exe", "txt", "tmp"].contains(kind)
            let sealed = Parcel.isSealed(path)
            guard sealed || quiet || Parcel(path) != nil, let values = try? fm.attributesOfItem(atPath: path),
                values[.type] as? FileAttributeType == .typeRegular, let size = values[.size] as? Int64, size > 0
            else { return }
            guard let parcel = quiet ? Parcel(path, head: head(path)) : Parcel(path) else {
                if sealed { closed.append(path) }
                return
            }
            if size > Parcel.largest || result.count >= 500 { closed.append(path) } else { result.append((path, parcel)) }
        }
        for root in roots where !skip.contains(where: { root == $0 || root.hasPrefix($0 + "/") }) {
            var folder: ObjCBool = false
            guard fm.fileExists(atPath: root, isDirectory: &folder) else { continue }
            if !folder.boolValue {
                add(root)
                continue
            }
            // Files inside an app came with it, signed.
            guard !root.hasSuffix(".app"),
                let list = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
            else { continue }
            while let item = list.nextObject() as? URL { add(item.path) }
        }
        return (result, closed)
    }

    // MARK: Temporary folders

    /// What a scan that ended in the middle may have left, as after a power cut.
    static func sweep() {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.path
        for name in (try? fm.contentsOfDirectory(atPath: base)) ?? [] where name.hasPrefix("Brisa-scan-") {
            erase(base + "/" + name)
        }
    }

    /// Closes an image that is still open and deletes the folder, never the content of an image.
    static func erase(_ folder: String) {
        let fm = FileManager.default
        func device(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path)[.systemNumber]) as? Int }
        guard (folder as NSString).lastPathComponent.hasPrefix("Brisa-scan-") else { return }
        let inside = folder + "/inside"
        if let own = device(inside), own != device(folder) {
            _ = Command.wait("/usr/bin/hdiutil", ["detach", inside, "-force"])
            guard device(inside) == nil || device(inside) == device(folder) else { return }
        }
        // An archive may bring folders that do not let anything out.
        _ = Command.wait("/bin/chmod", ["-R", "u+rwX", folder])
        try? fm.removeItem(atPath: folder)
    }

    // MARK: Apps

    /// Every app of a folder, at any depth, or the app itself.
    private static func apps(under folder: String) -> [String] {
        if folder.hasSuffix(".app") { return [folder] }
        guard let list = FileManager.default.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants])
        else { return [] }
        var result = [String]()
        while let item = list.nextObject() as? URL, result.count < 300 { if item.pathExtension == "app" { result.append(item.path) } }
        return result
    }

    /// Apps up to two levels down, where installers put them.
    private static func apps(in roots: [String]) -> [String] {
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
        }.filter { seen.insert($0).inserted && $0 != Bundle.main.bundleURL.path }
    }

    // MARK: Hashes

    /// What makes a finding the same as before: what was seen and what the file has now.
    static func mark(_ finding: Finding) -> String? {
        // Where it came from is not what it is.
        let seen = finding.evidence.filter { line in !["Arrived on", "Came from"].contains(where: line.hasPrefix) }
        var hash = SHA256()
        hash.update(data: Data((seen + [finding.name]).joined(separator: "\n").utf8))
        guard finding.path.hasPrefix("/") else { return text(hash.finalize()) }
        var info = stat()
        guard lstat(finding.path, &info) == 0 else { return nil }
        var files = [""]
        if info.st_mode & S_IFMT == S_IFDIR {
            // An app, a plug-in or a driver is all of its files. One that changes makes another thing.
            guard let list = FileManager.default.enumerator(atPath: finding.path) else { return nil }
            files = []
            while let name = list.nextObject() as? String {
                files.append("/" + name)
                if files.count > 200_000 { return nil }
            }
            files.sort()
        }
        var bytes: Int64 = 0
        for file in files {
            let path = finding.path + file
            guard lstat(path, &info) == 0 else { return nil }
            hash.update(data: Data("\n\(file)\n\(info.st_mode)\n".utf8))
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                bytes += info.st_size
                // What cannot be read whole cannot be known again.
                guard bytes < 6_000_000_000, let handle = FileHandle(forReadingAtPath: path) else { return nil }
                defer { try? handle.close() }
                do { while let part = try handle.read(upToCount: 4_000_000), !part.isEmpty { hash.update(data: part) } } catch { return nil }
            case S_IFLNK: hash.update(data: Data(((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "").utf8))
            default: break
            }
        }
        return text(hash.finalize())
    }
    private static func text(_ bytes: some Sequence<UInt8>) -> String {
        let digits = Array("0123456789abcdef")
        var result = ""
        for byte in bytes {
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 15)])
        }
        return result
    }

    static func digest(_ kind: MalwareRules.Digest, _ data: UnsafeRawBufferPointer) -> String {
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

    // MARK: ClamAV

    /// - Returns: false when it could not finish.
    func ask(_ program: String, _ roots: [String]) async -> Bool {
        let answer = await use(program, ["--recursive", "--infected", "--no-summary", "--"] + roots)
        // 0 means clean and 1 means found. With anything else it could not finish.
        guard answer.status == 0 || answer.status == 1 else { return stopped }
        add(answer.out.split(separator: "\n").compactMap { ClamAV.finding(String($0)) })
        return true
    }
}

// MARK: The screen

/// Looks for malware with what Apple keeps on this Mac and with the rules of Brisa, checks who made each app and what opens
/// alone and, when the person has it, asks ClamAV too. It only reads, sends nothing, and moves nothing by itself.
@MainActor @Observable final class Guardian {
    enum Mode: Sendable { case quick, full, chosen }
    struct Last: Codable, Sendable {
        let date: Date
        let found: Int
        let full: Bool
    }
    /// Everything that was found about one thing, with the most serious first.
    struct Case: Identifiable, Equatable {
        let target: String
        let main: Finding
        let others: [Finding]
        var id: String { target + "\u{0}" + main.name }
        var evidence: [String] {
            var seen = Set<String>()
            return (main.evidence + others.flatMap(\.evidence)).filter { seen.insert($0).inserted }
        }
    }
    /// What was just done, and how to undo it.
    struct Done: Equatable {
        let text: String
        let kept: [Kept]
    }
    static let key = "lastMalwareScan"
    static let pace = "malwareScanPace"
    static let paceSince = "malwareScanPaceSince"
    private(set) var library: Library?
    private(set) var loaded = false
    private(set) var clam: String?
    private(set) var last: Last?
    let startup: Startup
    private(set) var ledger = Ledger()
    /// What is in quarantine.
    private(set) var kept = [Kept]()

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
    private(set) var signed = 0
    private(set) var untold = 0
    /// Found, and not shown because the person trusts them.
    private(set) var trusted = 0
    /// Found by this scan and already put away by the person.
    private(set) var settled = 0
    private(set) var shields = [Shield: Bool]()
    /// Something is moving to or from the quarantine.
    private(set) var moving = false
    /// An app that was asked to quit and did not answer yet.
    private(set) var asking: String?
    var problem: String?
    var done: Done?

    let home: String
    let isolated: Bool
    private let bundles: [String]
    private let locker: Locker
    private var examiner: Examiner?
    private var preparing: Task<Void, Never>?
    /// The live protection uses it to close what it left open, when Brisa quits.
    var others = [Examiner]()

    private var folder: String { home + "/Library/Application Support/Brisa/Security" }

    /// - Parameter bundles: where the rules of Apple are.
    init(home: String? = nil, bundles: [String] = Library.places) {
        self.bundles = bundles
        var folder = home
        #if DEBUG
            folder = folder ?? ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        isolated = folder != nil
        self.home = folder ?? FileManager.default.homeDirectoryForCurrentUser.path
        locker = Locker(
            self.home + "/Library/Application Support/Brisa/Security/Quarantine", shared: isolated ? nil : Locker.system, home: self.home,
            own: Bundle.main.bundleURL.path)
        startup = Startup(home: self.home, isolated: isolated)
        ledger = Ledger.load(self.home + "/Library/Application Support/Brisa/Security/ledger.json")
        if !isolated, let data = UserDefaults.standard.data(forKey: Self.key) {
            last = try? JSONDecoder().decode(Last.self, from: data)
        }
    }

    // MARK: What it knows

    /// Reads the rules, when macOS changed them, and what opens alone.
    /// - Parameters:
    ///   - again: also when it was read less than a minute ago.
    ///   - quiet: nobody asked now.
    func prepare(again: Bool = false, quiet: Bool = false) async {
        // The screen, a scan and the live protection may ask at the same time.
        if let preparing { await preparing.value }
        let task = Task { await read(again: again, quiet: quiet) }
        preparing = task
        await task.value
        preparing = nil
    }

    private func read(again: Bool, quiet: Bool) async {
        await equip()
        await startup.refresh(library?.list, again: again, quiet: quiet) { [ledger] in ledger.trusts($0, mark: Examiner.mark) }
        // What opened alone and was solved in its own place, as a line taken out of a file, no longer waits.
        let still = Set(startup.findings.map(\.id))
        let solved = ledger.waiting.filter { $0.source == .startup && !still.contains($0.id) }
        if !solved.isEmpty {
            ledger.waiting.removeAll(where: solved.contains)
            save()
        }
        loaded = true
    }

    /// The rules only, for the live protection.
    func equip() async {
        // Brisa stays open for weeks. The rules are read again when macOS updates them.
        let known = library
        let first = known == nil && !loaded
        let (locker, bundles) = (locker, bundles)
        let (library, clam, kept) = await Task.detached(priority: .userInitiated) {
            if first {
                Examiner.sweep()
                locker.mend()
            }
            return (Library.load(known, from: bundles), ClamAV.places.first { FileManager.default.isExecutableFile(atPath: $0) }, locker.list())
        }.value
        self.library = library
        self.clam = clam
        if self.kept != kept { self.kept = kept }
    }

    /// Before Brisa quits.
    func leave() {
        examiner?.leave()
        others.forEach { $0.leave() }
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
        if !ledger.waiting.isEmpty { lines.append("Arrived and waiting for an answer: \(ledger.waiting.count)") }
        let inside = kept.isEmpty ? locker.list().count : kept.count
        if inside > 0 { lines.append("In quarantine: \(inside)") }
        for shield in Shield.allCases { if let on = shields[shield] { lines.append("\(shield.rawValue): \(on ? "on" : "off")") } }
        return lines
    }

    /// For the tests and for whoever needs only the rules.
    nonisolated static func load(_ known: Library? = nil) -> Library? { Library.load(known) }

    // MARK: Scan

    func quick() { begin(.quick, .quick, partial: false) { self.usual(personal: true) } }

    /// The quick scan, by schedule. It stays out of the screen, where the person may still have another result to decide, and
    /// what it finds waits with what arrived. Without anybody in front of the Mac, macOS may not ask anything, so what it
    /// would ask about stays out and is told, and no image is opened.
    /// - Returns: what is new, or `nil` when it could not be done.
    func patrol(personal: Bool) async -> [Finding]? {
        guard !busy else { return nil }
        await prepare(again: true, quiet: true)
        guard let library else { return nil }
        let began = Date()
        let memory = await remember(library, again: false)
        let examiner = Examiner(library, memory: memory, ledger: ledger)
        others.append(examiner)
        defer { others.removeAll { $0 === examiner } }
        var seen = Set<String>()
        let roots = usual(personal: personal).filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
        var order = Examiner.Order(roots: roots, skip: [locker.folder], parcels: ["\(home)/Downloads", "\(home)/Desktop"].filter(roots.contains))
        order.images = false
        let report = await examiner.run(order)
        let alone = startup.findings.filter { $0.level != .notice }
        let all = Self.merge(alone, report.findings)
        ledger.add(
            ScanRecord(
                kind: .scheduled, date: began, seconds: Date().timeIntervalSince(began), count: report.count, findings: all, stopped: examiner.stopped, partial: !personal))
        let known = Set(ledger.waiting.map(\.id))
        let serious = all.filter { $0.level != .notice }
        ledger.waiting = Array(Self.merge(ledger.waiting, serious).prefix(50))
        save()
        if !examiner.stopped {
            last = Last(date: Date(), found: Self.cases(serious).count, full: false)
            store()
        }
        keep(memory, whole: false)
        return serious.filter { !known.contains($0.id) }
    }

    private func usual(personal: Bool) -> [String] {
        var places: [String] = isolated ? [] : ["/Applications", "/Library/PrivilegedHelperTools"]
        for folder in personal ? ["Applications", "Downloads", "Desktop"] : ["Applications"] { places.append("\(home)/\(folder)") }
        places.append(contentsOf: Startup.folders(home, isolated))
        places.append(contentsOf: startup.residents.compactMap(\.program))
        return places
    }

    /// - Parameters:
    ///   - everything: with full access. Without it, macOS would interrupt the scan with a question for each private folder,
    ///     so those stay out and the result says it.
    ///   - again: also reads what did not change since the last scan.
    func full(everything: Bool, again: Bool = false) {
        begin(.full, .full, partial: !everything && !isolated, again: again) { [self] in
            isolated ? [home] : [home, "/Applications", "/Library", "/usr/local", "/opt", "/Users/Shared", "/private/tmp"]
        }
    }
    func check(_ paths: [String]) { begin(.chosen, .chosen, partial: false) { paths } }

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

    private func begin(_ mode: Mode, _ kind: ScanRecord.Kind, partial: Bool, again: Bool = false, _ places: @escaping @MainActor () -> [String]) {
        guard !busy else { return }
        reset()
        busy = true
        self.mode = mode
        self.partial = partial
        started = Date()
        stage = "Getting ready"
        Task {
            defer {
                busy = false
                stopping = false
                examiner = nil
            }
            await prepare(again: true)
            // A link the person chose stands for what it shows.
            var seen = Set<String>()
            let roots = places().filter { FileManager.default.fileExists(atPath: $0) }.map { mode == .chosen ? Examiner.real($0) : $0 }
                .filter { seen.insert($0).inserted }
            targets = roots
            guard !roots.isEmpty else {
                problem = "It is no longer here."
                return
            }
            guard let library else {
                problem = "The malware rules of macOS could not be read. Update macOS and try again."
                return
            }
            let wide = mode != .chosen
            let memory = wide ? await remember(library, again: again) : nil
            let examiner = Examiner(library, memory: memory, ledger: ledger)
            self.examiner = examiner
            if stopping { examiner.stop() }
            // What opens alone, except what is only worth knowing: that has a page of its own.
            let alone = wide ? startup.findings.filter { $0.level != .notice } : []
            findings = alone
            var order = Examiner.Order(roots: roots, parcels: wide ? ["\(home)/Downloads", "\(home)/Desktop"].filter(roots.contains) : roots)
            if wide && self.mode == .full { order.parcels = ["\(home)/Downloads", "\(home)/Desktop"] }
            order.skip = (kind == .full && partial ? Self.guarded(home) : []) + [locker.folder]
            order.whole = !wide
            order.fresh = !wide
            // Pictures and texts inside an app came with it, and its signature already covers them.
            order.everything = !wide && !roots.contains { $0.hasSuffix(".app") }
            // The person waits for what they chose. A wide scan leaves the Mac free for other things.
            order.priority = wide ? .utility : .userInitiated
            let report = await examiner.run(
                order, stage: { text in Task { @MainActor [weak self] in if self?.examiner === examiner { self?.stage = text } } },
                progress: { report in Task { @MainActor [weak self] in self?.show(report, alone, examiner) } })
            show(report, alone, examiner, end: true)
            if let clam, !wide, !examiner.stopped {
                stage = "Asking ClamAV"
                if await examiner.ask(clam, roots) { usedClam = !examiner.stopped } else {
                    problem = "ClamAV did not finish. Its list of viruses may need an update, with freshclam."
                }
                show(examiner.report, alone, examiner, end: true)
            }
            stopped = examiner.stopped
            finished = Date()
            if let memory, !stopped || memory.count > 0 { keep(memory, whole: self.mode == .full && !stopped && !partial) }
            write(kind)
        }
    }

    private func show(_ report: Examiner.Report, _ alone: [Finding], _ from: Examiner, end: Bool = false) {
        guard from === examiner, end || report.count.seen >= count.seen else { return }
        count = report.count
        opened = report.opened
        signed = report.signed
        untold = report.untold
        trusted = report.trusted
        findings = Self.merge(alone, report.findings)
    }

    // MARK: Memory of what did not change

    private var memoryFile: String { folder + "/seen.bin" }
    private func remember(_ library: Library, again: Bool) async -> ScanMemory {
        let (file, mark) = (memoryFile, library.rules.mark)
        return await Task.detached(priority: .userInitiated) { ScanMemory(rules: mark, data: again ? nil : FileManager.default.contents(atPath: file)) }.value
    }
    /// What the last scans already read, only to be asked.
    func recall(_ library: Library) async -> ScanMemory? {
        let (file, mark) = (memoryFile, library.rules.mark)
        return await Task.detached(priority: .utility) { FileManager.default.contents(atPath: file).map { ScanMemory(rules: mark, data: $0) } }.value
    }
    private func keep(_ memory: ScanMemory, whole: Bool) {
        let (file, folder) = (memoryFile, folder)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? memory.data(whole: whole).write(to: URL(fileURLWithPath: file), options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        }
    }

    // MARK: History

    private func save() {
        let (ledger, path) = (ledger, folder + "/ledger.json")
        Self.disk.async { ledger.save(path) }
    }
    /// One at a time, in order.
    private nonisolated static let disk = DispatchQueue(label: "org.brisa.ledger", qos: .utility)

    private func write(_ kind: ScanRecord.Kind) {
        let name = targets.first.map { ($0 as NSString).lastPathComponent }
        let end = finished ?? Date()
        ledger.add(
            ScanRecord(
                kind: kind, date: started, seconds: end.timeIntervalSince(started), count: count, findings: findings, stopped: stopped, partial: partial,
                target: mode == .chosen ? name.map { targets.count > 1 ? "\($0) and \(targets.count - 1) more" : $0 } : nil))
        save()
        if !stopped && mode != .chosen { keep() }
    }

    /// What the start screen and the assistant say later.
    private func keep() {
        last = Last(date: finished ?? Date(), found: Self.cases(findings).count { $0.main.level != .notice }, full: mode == .full)
        store()
    }
    private func store() {
        if !isolated { UserDefaults.standard.set(try? JSONEncoder().encode(last), forKey: Self.key) }
    }

    func clearHistory() {
        ledger.records = []
        save()
    }

    // MARK: What arrived

    /// From the live protection. What was already waiting is not told again.
    /// - Returns: what is new.
    func receive(_ found: [Finding], from path: String, count: ScanCount, seconds: Double) -> [Finding] {
        let known = Set(ledger.waiting.map(\.id))
        // What was found before in the same place gives way to what is there now.
        ledger.waiting.removeAll { Self.target($0) == path || $0.path == path || $0.path.hasPrefix(path + "/") }
        let serious = found.filter { $0.level != .notice }
        ledger.waiting = Array((serious + ledger.waiting).prefix(50))
        let new = serious.filter { !known.contains($0.id) }
        if !new.isEmpty {
            ledger.add(
                ScanRecord(
                    kind: .live, date: Date(), seconds: seconds, count: count, findings: new, target: (path as NSString).lastPathComponent))
        }
        if !serious.isEmpty || !known.isEmpty { save() }
        return new
    }

    /// What left by itself is no longer waiting.
    func tidy() {
        // Looking into a personal folder could make macOS ask, when Brisa is not the app that was allowed.
        let free = isolated || Doors.open()
        let personal = ["\(home)/Downloads/", "\(home)/Desktop/"]
        let gone = ledger.waiting.filter { item in
            item.path.hasPrefix("/") && (free || !personal.contains(where: item.path.hasPrefix)) && !FileManager.default.fileExists(atPath: Self.target(item))
        }
        guard !gone.isEmpty else { return }
        ledger.waiting.removeAll { item in gone.contains(item) }
        save()
    }

    // MARK: After the scan

    func stop() {
        guard busy else { return }
        stopping = true
        examiner?.stop()
    }

    func reset() {
        guard !busy else { return }
        findings = []
        count = ScanCount()
        finished = nil
        stopped = false
        problem = nil
        done = nil
        usedClam = false
        partial = false
        opened = 0
        signed = 0
        untold = 0
        trusted = 0
        settled = 0
        targets = []
    }

    nonisolated static func merge(_ a: [Finding], _ b: [Finding]) -> [Finding] {
        var seen = Set<String>()
        return (a + b).filter { seen.insert($0.id).inserted }.sorted { $0.level == $1.level ? $0.path < $1.path : $0.level < $1.level }
    }

    /// Several findings about one app are one thing to decide.
    nonisolated static func cases(_ findings: [Finding]) -> [Case] {
        var order = [String]()
        var groups = [String: [Finding]]()
        for finding in findings {
            let key = finding.source == .startup ? finding.id : target(finding)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(finding)
        }
        return order.compactMap { key in
            guard let all = groups[key]?.sorted(by: { $0.level < $1.level }), let main = all.first else { return nil }
            return Case(target: target(main), main: main, others: Array(all.dropFirst()))
        }.sorted { $0.main.level == $1.main.level ? $0.target < $1.target : $0.main.level < $1.main.level }
    }

    /// Taking one file out of an app would only break it, so the whole app goes.
    nonisolated static func target(_ finding: Finding) -> String {
        var path = ""
        for part in finding.path.split(separator: "/") {
            path += "/" + part
            if part.hasSuffix(".app") { return path }
        }
        return finding.path
    }

    /// Settings, and texts that macOS and the Terminal need, are changed in their own place and never moved.
    nonisolated static func movable(_ finding: Finding, home: String) -> Bool {
        guard finding.harm != .setting, finding.harm != .running, finding.path.hasPrefix("/") else { return false }
        let name = (finding.path as NSString).lastPathComponent
        let own = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".bashrc", ".bash_profile", ".bash_login", ".profile", ".bash_logout"]
        if own.contains(name) && (finding.path as NSString).deletingLastPathComponent == home { return false }
        return Locker.allows(target(finding), home: home, own: Bundle.main.bundleURL.path)
    }

    /// An item that opens alone and the program it opens are the same threat. A program that only runs what others write, or
    /// that has a known maker, is not: it stays, unless something was found in it too.
    func companions(_ finding: Finding) -> [String] {
        guard finding.source == .startup, let item = startup.residents.first(where: { $0.place == finding.path }), let program = item.program,
            !Residents.isRunner(program), FileManager.default.fileExists(atPath: program)
        else { return [] }
        let target = Self.target(Finding(path: program, name: "", level: .notice, reason: ""))
        switch item.maker {
        case .apple: return []
        case .known, .unknown:
            guard (findings + ledger.waiting).contains(where: { $0.source != .startup && $0.level == .malware && Self.target($0) == target }) else { return [] }
        case .nobody, .changed, .revoked, .gone: break
        }
        guard target != Self.target(finding), !Residents.isWorkshop(target), Locker.allows(target, home: home, own: Bundle.main.bundleURL.path) else { return [] }
        return [target]
    }

    /// What launchd keeps open because of this file, or with this program.
    private func services(_ target: String) -> [Locker.Service] {
        startup.residents.compactMap { item in
            guard item.kind == .agent || item.kind == .daemon, item.place.hasSuffix(".plist"),
                item.place == target || item.program == target || item.program?.hasPrefix(target + "/") == true
            else { return nil }
            return Locker.Service(target: (item.kind == .daemon ? "system/" : "gui/\(getuid())/") + item.name, file: item.place)
        }
    }

    /// The app that is open from there now, to say what will happen to it.
    func running(_ finding: Finding) -> String? {
        ([Self.target(finding)] + companions(finding)).flatMap(Quarantine.apps).first.map { $0.localizedName ?? "The app" }
    }

    /// Known malware is ended when it moves, and has nothing to save. Any other app is asked to quit first.
    /// - Returns: why it cannot go on.
    private func quit(_ targets: [String], _ finding: Finding) async -> String? {
        guard finding.level != .malware, let name = targets.flatMap(Quarantine.apps).first?.localizedName else { return nil }
        asking = name
        defer { asking = nil }
        let left = await Quarantine.ask(targets)
        guard let first = left.first else { return nil }
        return "“\(first)” is still open, so nothing was moved. It may be asking you something. Quit it and try again."
    }

    private func solved(_ targets: [String]) async {
        settled += Self.cases(findings).count { targets.contains($0.target) }
        findings.removeAll { targets.contains(Self.target($0)) }
        ledger.waiting.removeAll { targets.contains(Self.target($0)) }
        save()
        if finished != nil && mode != .chosen { keep() }
        await prepare(again: true)
    }

    func remove(_ finding: Finding) {
        let target = Self.target(finding)
        guard Locker.allows(target, home: home, own: Bundle.main.bundleURL.path) else {
            problem = LockerError.protected.text
            return
        }
        problem = nil
        moving = true
        let services = services(target)
        let now = finding.level == .malware
        Task {
            defer { moving = false }
            if let reason = await quit([target], finding) {
                problem = reason
                return
            }
            let (failure, ended) = await Task.detached(priority: .userInitiated) { () -> (String?, Bool) in
                let before = Quarantine.open(target)
                do {
                    let place = try Mover.move(URL(fileURLWithPath: target), elevated: true)
                    return (nil, await Quarantine.end(before, [target] + (place.map { [$0.path] } ?? []), services: services, now: now))
                } catch { return (error.localizedDescription, true) }
            }.value
            if let failure {
                problem = failure
                return
            }
            await solved([target])
            if !ended { problem = "“\((target as NSString).lastPathComponent)” is in the Trash, and it is still open. Restart the Mac to end it." }
        }
    }

    // MARK: Quarantine

    /// Makes it harmless at once. It can always come back.
    func isolate(_ finding: Finding) {
        let targets = [Self.target(finding)] + companions(finding)
        guard Locker.allows(targets[0], home: home, own: Bundle.main.bundleURL.path) else {
            problem = LockerError.protected.text
            return
        }
        problem = nil
        done = nil
        moving = true
        let locker = locker
        let now = finding.level == .malware
        let work = targets.map { ($0, services($0)) }
        let name = running(finding)
        Task {
            defer { moving = false }
            if let reason = await quit(targets, finding) {
                problem = reason
                return
            }
            var kept = [Kept]()
            var ended = true
            for (target, services) in work {
                let before = await Task.detached(priority: .userInitiated) { Quarantine.open(target) }.value
                do {
                    let item = try await Quarantine.take(target, finding, locker, services: services, now: now)
                    kept.append(item)
                    let places = [target, locker.place(item)]
                    let good = await Task.detached(priority: .userInitiated) { await Quarantine.end(before, places, services: services, now: now) }.value
                    ended = ended && good
                } catch {
                    problem = (error as? Problem)?.text ?? error.localizedDescription
                    if let name, !now { problem = (problem ?? "") + " “\(name)” was closed." }
                    break
                }
            }
            guard !kept.isEmpty else { return }
            self.kept = locker.list()
            await solved(kept.map(\.original))
            let first = "“\(kept[0].name)”"
            var text = kept.count > 1 ? "\(first) and what it opens are in quarantine. They can no longer run." : "\(first) is in quarantine. It can no longer run."
            if !ended { text = "\(first) is in quarantine, and what was open from it still runs. Restart the Mac to end it." }
            done = Done(text: text, kept: kept)
        }
    }

    /// It was a mistake: everything as it was, and Brisa does not say it again while the file is the same.
    func restore(_ list: [Kept], trust: Bool = true) {
        problem = nil
        done = nil
        moving = true
        let locker = locker
        Task {
            defer { moving = false }
            for item in list.reversed() {
                do { try await Quarantine.restore(item, locker) } catch {
                    problem = "“\(item.name)” did not come back. " + ((error as? Problem)?.text ?? error.localizedDescription)
                    break
                }
                guard trust, item.finding.path == item.original || item.finding.path.hasPrefix(item.original + "/") else { continue }
                let finding = item.finding
                if let mark = await Task.detached(priority: .userInitiated, operation: { Examiner.mark(finding) }).value { ledger.trust(finding, mark: mark) }
            }
            kept = locker.list()
            save()
            await prepare(again: true)
        }
    }

    /// From the quarantine to the Trash, with its own name. It stays there until the person empties it.
    func discard(_ item: Kept) {
        problem = nil
        moving = true
        let locker = locker
        Task {
            defer { moving = false }
            do { try await Quarantine.discard(item, locker) } catch { problem = (error as? Problem)?.text ?? error.localizedDescription }
            kept = locker.list()
        }
    }

    // MARK: Trust

    func trust(_ item: Case) {
        problem = nil
        let all = [item.main] + item.others
        Task {
            let marks = await Task.detached(priority: .userInitiated) { all.map(Examiner.mark) }.value
            for (finding, mark) in zip(all, marks) { if let mark { ledger.trust(finding, mark: mark) } }
            let ids = Set(all.map(\.id))
            findings.removeAll { ids.contains($0.id) }
            ledger.waiting.removeAll { ids.contains($0.id) }
            save()
            if finished != nil && mode != .chosen { keep() }
            await prepare(again: true)
        }
    }
    func distrust(_ item: Trusted) {
        ledger.trusted.removeAll { $0.id == item.id }
        save()
        Task { await prepare(again: true) }
    }
}
