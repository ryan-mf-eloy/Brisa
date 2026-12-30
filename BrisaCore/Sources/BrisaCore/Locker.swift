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
}

public enum LockerError: Error, Equatable, Sendable {
    case protected, gone, linked, occupied, noFolder, otherDisk, notAllowed, failed(String)
    public var text: String {
        switch self {
        case .protected: "macOS needs it, so it stays."
        case .gone: "It is no longer here."
        case .linked: "Its path has a link, so Brisa does not touch it."
        case .occupied: "Another item is already in the original place."
        case .noFolder: "The folder where it was is no longer here."
        case .otherDisk: "It is on another disk, where there is no quarantine. Move it to the Trash."
        case .notAllowed: "macOS did not allow it."
        case .failed(let text): text
        }
    }
}

/// The quarantine: a folder that only the person can open. What comes in loses every permission, so that it can neither run
/// nor be read, and waits there until the person gives it back or sends it to the Trash. Brisa never erases it.
public struct Locker: Sendable {
    public let folder: String
    public init(_ folder: String) { self.folder = folder }

    public func place(_ kept: Kept) -> String { folder + "/" + kept.id.uuidString + "/item" }
    private func note(_ id: UUID) -> String { folder + "/" + id.uuidString + "/note.json" }

    /// Newest first. A folder without its note is left alone.
    public func list() -> [Kept] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let decoder = JSONDecoder()
        return names.compactMap { name -> Kept? in
            guard let id = UUID(uuidString: name), let data = FileManager.default.contents(atPath: note(id)),
                let kept = try? decoder.decode(Kept.self, from: data), kept.id == id, Scope.valid(kept.original)
            else { return nil }
            var info = BrisaStat()
            return br_info(-1, place(kept), &info) == 0 ? kept : nil
        }.sorted { $0.date > $1.date }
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

    /// The folder of one item, with its note. The note comes first: if something fails in the middle, it is known what was there.
    public func admit(_ kept: Kept) throws(LockerError) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            try fm.createDirectory(atPath: folder + "/" + kept.id.uuidString, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(kept).write(to: URL(fileURLWithPath: note(kept.id)), options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: note(kept.id))
        } catch { throw .failed("The quarantine could not be opened. " + error.localizedDescription) }
    }

    /// Takes away the note and the empty folder. Anything still inside keeps both where they are.
    public func forget(_ kept: Kept) {
        var info = BrisaStat()
        guard br_info(-1, place(kept), &info) == ENOENT else { return }
        unlink(note(kept.id))
        rmdir(folder + "/" + kept.id.uuidString)
    }

    /// Moves an item in. For the ones of the administrator there is `script(takes:)`.
    public func take(_ kept: Kept) throws(LockerError) {
        try admit(kept)
        do throws(LockerError) {
            try Self.move(kept.original, place(kept))
            guard chmod(place(kept), 0) == 0 else { throw .notAllowed }
        } catch {
            forget(kept)
            throw error
        }
    }

    /// Gives it back, as it was. Never on top of something else.
    public func restore(_ kept: Kept) throws(LockerError) {
        let place = place(kept)
        guard chmod(place, mode_t(kept.mode)) == 0 else { throw errno == ENOENT ? .gone : .notAllowed }
        do throws(LockerError) { try Self.move(place, kept.original) } catch {
            chmod(place, 0)
            throw error
        }
        forget(kept)
    }

    /// With its own name and permissions again, still inside, ready to go to the Trash.
    public func unwrap(_ kept: Kept) -> String? {
        let place = place(kept)
        // Of the administrator: the Finder asks for the password, and the name stays.
        guard chmod(place, mode_t(kept.mode)) == 0 else { return kept.elevated ? place : nil }
        guard kept.name != "note.json", !kept.name.isEmpty else { return place }
        let named = (place as NSString).deletingLastPathComponent + "/" + kept.name
        do throws(LockerError) { try Self.move(place, named) } catch { return place }
        return named
    }
    /// It did not go: closed again.
    public func wrap(_ kept: Kept) {
        let place = place(kept)
        let named = (place as NSString).deletingLastPathComponent + "/" + kept.name
        if kept.name != "note.json" { try? Self.move(named, place) }
        chmod(place, 0)
    }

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

    /// Runs with the password of the administrator. `mv -n` never replaces anything, and the last line proves that it moved.
    public func script(takes kept: Kept) -> String {
        let from = Self.quoted(kept.original)
        let to = Self.quoted(place(kept))
        var lines = [String]()
        if kept.original.hasPrefix("/Library/LaunchDaemons/") { lines.append("/bin/launchctl bootout system \(from) 2>/dev/null || true") }
        lines += ["[ ! -L \(from) ] && [ ! -e \(to) ] || exit 3", "/bin/mv -n \(from) \(to)", "/bin/chmod 000 \(to)", "[ -e \(to) ] && [ ! -e \(from) ]"]
        return lines.joined(separator: "\n") + "\n"
    }
    public func script(restores kept: Kept) -> String {
        let from = Self.quoted(place(kept))
        let to = Self.quoted(kept.original)
        return [
            "[ ! -L \(from) ] && [ -e \(from) ] && [ ! -e \(to) ] || exit 3", "/bin/chmod \(String(kept.mode, radix: 8)) \(from)", "/bin/mv -n \(from) \(to)",
            "[ -e \(to) ] && [ ! -e \(from) ]",
        ].joined(separator: "\n") + "\n"
    }
}
