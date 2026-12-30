import FileProbe
import Foundation

/// Something in quarantine: where it was, what was found and what is needed to give it back as it was.
public struct Kept: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let original: String
    public let finding: Finding
    public let date: Date
    public let bytes: Int64
    public let folder: Bool
    /// The permissions it had, to put back.
    public let mode: Int
    /// It belongs to the administrator, so it only goes back with the password.
    public let elevated: Bool
    /// The site it came from and the program that brought it, when macOS wrote it down.
    public let origin: [String]
    public var name: String { (original as NSString).lastPathComponent }
    /// What goes back: reading, writing and running, and never the right to act as another user. The note may have been
    /// changed by somebody, so whatever it says has to be a possible value.
    var bits: Int { mode & 0o777 }
}

public enum LockerError: Error, Equatable, Sendable {
    case protected, gone, linked, occupied, noFolder, otherDisk, notAllowed, leaving, failed(String)
    public var text: String {
        switch self {
        case .protected: "macOS needs it, so it stays."
        case .gone: "It is no longer here."
        case .linked: "Its path has a link, so Brisa does not touch it."
        case .occupied: "Another item is already in the original place."
        case .noFolder: "The folder where it was is no longer here."
        case .otherDisk: "It is on another disk, where there is no quarantine. Move it to the Trash."
        case .notAllowed: "macOS did not allow it."
        case .leaving: "It was already on its way to the Trash. Finish that instead."
        case .failed(let text): text
        }
    }
}

/// The quarantine. What comes in loses every permission, so that it can neither run nor be read, and waits there until the
/// person gives it back or sends it to the Trash. Brisa never erases it.
///
/// There are two. What is of the person waits in a folder of the person. What is of the administrator waits in a folder where
/// only the administrator writes, with its note: any program of the person could change a note in the first one, and going
/// back with the password would then put any file in any place.
public struct Locker: Sendable {
    /// The one of the person.
    public let folder: String
    /// The one of the administrator. Everybody can read the notes, and nobody can change them.
    let shared: String?
    private let home: String
    private let own: String?
    public static let system = "/Library/Application Support/Brisa"

    /// - Parameter own: the place of Brisa itself, which never enters.
    public init(_ folder: String, shared: String? = nil, home: String, own: String? = nil) {
        self.folder = folder
        self.shared = shared
        self.home = home
        self.own = own
    }

    private var store: String { (shared ?? "/nowhere") + "/Quarantine" }
    private func box(_ kept: Kept) -> String { (kept.elevated ? store : folder) + "/" + kept.id.uuidString }

    /// Where the item is now. On its way to the Trash it has its own name again.
    public func place(_ kept: Kept) -> String {
        let usual = box(kept) + "/item"
        let named = leaving(kept)
        return !Self.exists(usual) && Self.exists(named) ? named : usual
    }
    private func leaving(_ kept: Kept) -> String {
        // The note has a name of its own there.
        let name = kept.name == "note.json" || kept.name.isEmpty ? "item.json" : kept.name
        return box(kept) + (kept.elevated ? "/out/" : "/") + name
    }
    private func note(_ kept: Kept) -> String { box(kept) + "/note.json" }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
    /// Only the administrator could have written it.
    private static func isGuarded(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_uid == 0 && info.st_mode & 0o022 == 0 && info.st_mode & S_IFMT != S_IFLNK
    }

    /// Newest first. A folder without its note is left alone, and so is a note that asks for something that never enters here.
    public func list() -> [Kept] {
        var all = notes(in: folder).filter { !$0.elevated }
        if let shared, Self.isGuarded(shared), Self.isGuarded(store) {
            all += notes(in: store).filter { $0.elevated && Self.isGuarded(box($0)) && Self.isGuarded(note($0)) }
        }
        return all.filter { Self.allows($0.original, home: home, own: own) && Self.exists(place($0)) }.sorted { $0.date > $1.date }
    }
    private func notes(in folder: String) -> [Kept] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let decoder = JSONDecoder()
        return names.compactMap { name in
            guard let id = UUID(uuidString: name), let data = FileManager.default.contents(atPath: folder + "/" + name + "/note.json"), data.count < 1_000_000,
                let kept = try? decoder.decode(Kept.self, from: data), kept.id == id
            else { return nil }
            return kept
        }
    }

    /// Closes again what was on its way to the Trash when Brisa ended. Once, when it opens.
    public func mend() {
        for kept in list() where !kept.elevated {
            var info = stat()
            let place = place(kept)
            if lstat(place, &info) == 0, info.st_mode & 0o777 != 0 || place != box(kept) + "/item" { wrap(kept) }
        }
    }

    /// Never the system, never Brisa, never a whole folder of the person.
    public static func allows(_ path: String, home: String, own: String?) -> Bool {
        guard Scope.valid(path), path != home, path != own, !home.hasPrefix(path + "/") else { return false }
        let system = ["/System", "/bin", "/sbin", "/usr/bin", "/usr/lib", "/usr/libexec", "/usr/sbin", "/usr/share", "/private/etc", "/etc", "/dev", "/Library/Apple"]
        if system.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return false }
        let parts = path.split(separator: "/")
        // `/Applications`, `/Library/LaunchAgents` and their neighbors are places, not things.
        if parts.count < 2 || ["/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools", "/private/tmp", "/private/var"].contains(path) { return false }
        let places = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Applications", "Library/LaunchAgents"]
        return !places.contains { path == home + "/" + $0 }
    }

    /// What will be needed later, read before anything moves.
    public func prepare(_ path: String, _ finding: Finding, origin: [String] = [], date: Date = Date()) throws(LockerError) -> Kept {
        let parent = br_root((path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { throw errno == ENOENT ? .gone : errno == EACCES || errno == EPERM ? .notAllowed : .linked }
        defer { close(parent) }
        var info = BrisaStat()
        let name = (path as NSString).lastPathComponent
        guard br_info(parent, name, &info) == 0 else { throw .gone }
        guard info.regular != 0 || info.directory != 0 else { throw .linked }
        var details = stat()
        guard fstatat(parent, name, &details, AT_SYMLINK_NOFOLLOW) == 0 else { throw .gone }
        let mine = info.owner == Int64(getuid())
        return Kept(
            id: UUID(), original: path, finding: finding, date: date, bytes: info.directory != 0 ? Self.size(path) : info.bytes,
            folder: info.directory != 0, mode: Int(details.st_mode & 0o7777),
            elevated: br_writable(parent) == 0 || !mine, origin: origin)
    }

    /// Never through a link: what is behind it is another file.
    private static func set(_ mode: Int, _ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        guard info.st_mode & S_IFMT != S_IFLNK else {
            errno = EMLINK
            return false
        }
        #if canImport(Darwin)
            return fchmodat(AT_FDCWD, path, mode_t(mode), AT_SYMLINK_NOFOLLOW) == 0
        #else
            return chmod(path, mode_t(mode)) == 0
        #endif
    }

    private static func size(_ folder: String) -> Int64 {
        guard let list = FileManager.default.enumerator(atPath: folder) else { return 0 }
        var sum: Int64 = 0
        var count = 0
        while count < 200_000, list.nextObject() != nil {
            count += 1
            sum += (list.fileAttributes?[.type] as? FileAttributeType) == .typeRegular ? (list.fileAttributes?[.size] as? NSNumber)?.int64Value ?? 0 : 0
        }
        return sum
    }

    /// The folder of one item of the person, with its note. The note comes first: if something fails in the middle, it is known
    /// what was there.
    public func admit(_ kept: Kept) throws(LockerError) {
        guard !kept.elevated else { throw .notAllowed }
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            try fm.createDirectory(atPath: box(kept), withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(kept).write(to: URL(fileURLWithPath: note(kept)), options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: note(kept))
        } catch { throw .failed("The quarantine could not be opened. " + error.localizedDescription) }
    }

    /// Takes away the note and the empty folder. Anything still inside keeps both where they are.
    public func forget(_ kept: Kept) {
        guard !kept.elevated, !Self.exists(place(kept)) else { return }
        unlink(note(kept))
        rmdir(box(kept))
    }

    /// Moves an item in. For the ones of the administrator there is `script(takes:)`.
    public func take(_ kept: Kept) throws(LockerError) {
        guard Self.allows(kept.original, home: home, own: own) else { throw .protected }
        try admit(kept)
        do throws(LockerError) {
            try Self.move(kept.original, place(kept))
            guard Self.set(0, place(kept)) else { throw .notAllowed }
        } catch {
            forget(kept)
            throw error
        }
    }

    /// Gives it back, as it was. Never on top of something else.
    public func restore(_ kept: Kept) throws(LockerError) {
        guard !kept.elevated else { throw .notAllowed }
        guard Self.allows(kept.original, home: home, own: own) else { throw .protected }
        let place = place(kept)
        guard Self.exists(place) else { throw .gone }
        guard Self.set(kept.bits, place) else { throw errno == EMLINK ? .linked : .notAllowed }
        do throws(LockerError) { try Self.move(place, kept.original) } catch {
            _ = Self.set(0, place)
            throw error
        }
        forget(kept)
    }

    /// With its own name and permissions again, still inside, ready to go to the Trash. It stays in the list until it leaves.
    public func unwrap(_ kept: Kept) -> String? {
        let place = place(kept)
        // The one of the administrator was prepared with the password, by `script(releases:)`.
        if kept.elevated { return place == leaving(kept) ? place : nil }
        guard Self.set(kept.bits, place) else { return nil }
        let named = leaving(kept)
        if place != named { do throws(LockerError) { try Self.move(place, named) } catch { return place } }
        return named
    }
    /// It did not go: closed again.
    public func wrap(_ kept: Kept) {
        guard !kept.elevated else { return }
        let usual = box(kept) + "/item"
        let place = place(kept)
        if place != usual { try? Self.move(place, usual) }
        _ = Self.set(0, self.place(kept))
    }
    /// It waits with its own name, and no password is needed anymore.
    public func isLeaving(_ kept: Kept) -> Bool { place(kept) == leaving(kept) }

    private static func move(_ from: String, _ to: String) throws(LockerError) {
        func open(_ path: String, _ missing: LockerError) throws(LockerError) -> Int32 {
            let folder = br_root((path as NSString).deletingLastPathComponent)
            guard folder >= 0 else { throw errno == ENOENT ? missing : errno == EACCES || errno == EPERM ? .notAllowed : .linked }
            return folder
        }
        let source = try open(from, .gone)
        defer { close(source) }
        let target = try open(to, .noFolder)
        defer { close(target) }
        switch br_rename(source, (from as NSString).lastPathComponent, target, (to as NSString).lastPathComponent) {
        case 0: return
        case EEXIST: throw .occupied
        case ENOENT: throw .gone
        case EXDEV: throw .otherDisk
        case EACCES, EPERM: throw .notAllowed
        case let code: throw .failed(String(cString: strerror(code)))
        }
    }

    // MARK: Items of the administrator

    /// One word for the shell, whatever is in the name.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// A program that macOS keeps open: its name for launchd, and the property list it came from.
    public struct Service: Sendable, Equatable {
        public let target, file: String
        public init(target: String, file: String) {
            self.target = target
            self.file = file
        }
    }

    /// The folder where only the administrator writes, checked from the first to the last. Everything after works inside it,
    /// or inside a folder that was entered and compared: a path that changes in the middle leads nowhere.
    private func opening(_ kept: Kept) -> [String] {
        [
            "set -u", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "umask 022", "stop() { echo \"$1\" >&2; exit 3; }",
            // Never enters a folder that a link shows. The two families of `mv` say it in another way.
            "flags=-hn; if mv --version >/dev/null 2>&1; then flags=-nT; fi",
            "store=\(Self.quoted(shared ?? "/nowhere"))", "box=\"$store/Quarantine/\(kept.id.uuidString)\"",
            "safe() { [ -d \"$1\" ] && [ ! -L \"$1\" ] && [ -O \"$1\" ]; }",
        ]
    }
    private func entering(_ kept: Kept) -> [String] {
        let parent = (kept.original as NSString).deletingLastPathComponent
        return [
            "name=\(Self.quoted("./" + kept.name))", "cd \(Self.quoted(parent)) 2>/dev/null || stop 'The folder where it was is no longer here.'",
            "[ \"$(pwd -P)\" = \(Self.quoted(parent)) ] || stop 'Its path has a link, so Brisa does not touch it.'",
        ]
    }

    /// Runs with the password of the administrator.
    /// - Parameters:
    ///   - services: what launchd keeps open because of it. Only when it really came from that file: a false item may use the
    ///     name of a good one.
    ///   - force: ends every program that runs from it.
    public func script(takes kept: Kept, services: [Service] = [], force: Bool = false) throws(LockerError) -> String {
        guard kept.elevated, shared != nil, Self.allows(kept.original, home: home, own: own) else { throw .protected }
        // Everybody on this Mac can read this note. Where the file came from is only of the person.
        let secret = ["Came from", "Arrived on"]
        let finding = Finding(
            path: kept.finding.path, name: kept.finding.name, level: kept.finding.level, reason: kept.finding.reason, source: kept.finding.source,
            harm: kept.finding.harm, evidence: kept.finding.evidence.filter { line in !secret.contains(where: line.hasPrefix) })
        let open = Kept(
            id: kept.id, original: kept.original, finding: finding, date: kept.date, bytes: kept.bytes, folder: kept.folder, mode: kept.bits, elevated: true, origin: [])
        guard let data = try? JSONEncoder().encode(open) else { throw .failed("The note could not be written.") }
        var lines = opening(kept)
        lines += [
            "for part in \"$store\" \"$store/Quarantine\"; do",
            "  [ -e \"$part\" ] || [ -L \"$part\" ] || mkdir \"$part\"", "  safe \"$part\" || stop 'The quarantine is not safe.'", "  chmod 755 \"$part\"", "done",
            // What already went to the Trash leaves its empty folder.
            "for old in \"$store/Quarantine\"/*; do",
            "  if [ ! -e \"$old/item\" ] && [ -z \"$(ls -A \"$old/out\" 2>/dev/null)\" ]; then rm -f \"$old/note.json\"; rmdir \"$old/out\" \"$old\" 2>/dev/null; fi", "done",
        ]
        lines += entering(kept)
        lines += [
            "[ -e \"$name\" ] && [ ! -L \"$name\" ] || stop 'It is no longer here.'", "mkdir \"$box\" || stop 'The quarantine did not open.'",
            "printf '%s' \(Self.quoted(String(decoding: data, as: UTF8.self))) > \"$box/note.json\"", "mv $flags \"$name\" \"$box/item\"",
            // It may have become a link after the question. A link goes back, and what it shows is never touched.
            "if [ -L \"$box/item\" ]; then mv $flags \"$box/item\" \"$name\"; fi",
            "if [ ! -e \"$box/item\" ] || [ -L \"$box/item\" ]; then rm -f \"$box/note.json\"; rmdir \"$box\"; stop 'It changed in the meantime.'; fi",
            "chmod 000 \"$box/item\"",
        ]
        for service in services {
            let (target, line) = (Self.quoted(service.target), Self.quoted("\tpath = " + service.file))
            lines.append("if launchctl print \(target) 2>/dev/null | grep -qxF \(line); then launchctl bootout \(target) >/dev/null 2>&1; fi")
        }
        if force {
            lines += [
                "from=\(Self.quoted(kept.original))", "ps -axo pid=,comm= | while read -r id program; do",
                "  case \"$program\" in \"$from\"|\"$from\"/*) kill -9 \"$id\" 2>/dev/null;; esac", "done",
            ]
        }
        lines.append("exit 0")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Gives it back. The note was written by the administrator, and what it asks is checked again.
    public func script(restores kept: Kept) throws(LockerError) -> String {
        guard kept.elevated, shared != nil, Self.allows(kept.original, home: home, own: own) else { throw .protected }
        guard !isLeaving(kept) else { throw .leaving }
        var lines = opening(kept) + ["safe \"$store\" && safe \"$store/Quarantine\" && safe \"$box\" || stop 'The quarantine is not safe.'"]
        lines.append("[ -e \"$box/item\" ] && [ ! -L \"$box/item\" ] || stop 'It is no longer here.'")
        lines += entering(kept)
        lines += [
            "[ ! -e \"$name\" ] && [ ! -L \"$name\" ] || stop 'Another item is already in the original place.'",
            "chmod \(String(kept.bits, radix: 8)) \"$box/item\"", "mv $flags \"$box/item\" \"$name\"",
            "if [ -e \"$box/item\" ]; then chmod 000 \"$box/item\"; stop 'It did not go back.'; fi", "rm -f \"$box/note.json\"", "rmdir \"$box\"", "exit 0",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Hands it to the person, who can then send it to the Trash. The names inside are given while nobody else can enter, and
    /// the folder around them comes last.
    public func script(releases kept: Kept, to user: UInt32) throws(LockerError) -> String {
        guard kept.elevated, shared != nil else { throw .protected }
        let name = (leaving(kept) as NSString).lastPathComponent
        var lines = opening(kept) + ["safe \"$store\" && safe \"$store/Quarantine\" && safe \"$box\" || stop 'The quarantine is not safe.'"]
        lines += [
            "[ -e \"$box/item\" ] && [ ! -L \"$box/item\" ] || stop 'It is no longer here.'", "[ -d \"$box/out\" ] || mkdir \"$box/out\"",
            "safe \"$box/out\" || stop 'The quarantine is not safe.'", "chmod 700 \"$box/out\"", "out=\"$box/out\"/\(Self.quoted(name))",
            "mv $flags \"$box/item\" \"$out\"", "[ -e \"$out\" ] || stop 'It did not leave.'", "chmod -R a-s,u+rwX \"$out\"", "chown -hR \(user) \"$out\"",
            "chown \(user) \"$box/out\"", "exit 0",
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}
