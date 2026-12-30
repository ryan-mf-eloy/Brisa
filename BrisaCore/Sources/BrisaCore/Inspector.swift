import FileProbe
import Foundation

/// Judges one item that was found by its name, by the same rules of a scan. A scan learns what is around an item on the
/// way down to it. Here the path tells it, so that something inside an app, behind a link or on another disk is never
/// taken for a file of the person.
public struct Inspector: Sendable {
    let scope: Scope
    let allowed: ItemCheck

    /// What a folder says about everything inside it.
    struct Around: Sendable {
        var stop: Care?
        var project = false
        var writable = false
    }
    /// Many results share a folder, and each folder is looked at once for each search.
    public struct Memory {
        var folders = [String: Around]()
        /// Disks come and go, so each search looks at them again.
        let disks: Disks
        public init(_ disks: Disks) { self.disks = disks }
    }

    public init(home: String, allowed: @escaping ItemCheck) {
        scope = .everything(home)
        self.allowed = allowed
    }
    public func memory() -> Memory { Memory(Disks(home: scope.home)) }

    /// One form for the same place. The disk with the files of the person also appears inside the one of macOS.
    public static func plain(_ path: String) -> String {
        let double = "/System/Volumes/Data/"
        return path.hasPrefix(double) ? "/" + path.dropFirst(double.count) : path
    }

    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1e9) }

    /// What the outside of an item tells. Nothing is opened, because opening some folders makes macOS ask the person
    /// something, and nobody wants a question for each letter.
    public func glance(_ path: String, id: Int64, memory: inout Memory) -> Entry? {
        let seen = Self.now()
        var meta = BrisaStat()
        guard Scope.valid(path), path != "/" else { return nil }
        if memory.disks.isRemote(path) {
            // It is known by its name alone, because a server that is gone would never answer. Not even its icon is asked.
            return entry(path, id, meta, .file, (.protected, .away), seen: seen, glance: false)
        }
        switch br_info(AT_FDCWD, path, &meta) {
        case 0: break
        case EPERM, EACCES:
            // It is there, and macOS tells nothing about it. That is an answer too.
            let named: Kind = path.hasSuffix(".app") ? .application : .file
            return entry(path, id, meta, named, (.protected, .unread), seen: seen, glance: false).closed()
        default: return nil
        }
        let around = around((path as NSString).deletingLastPathComponent, &memory)
        let folder = meta.directory != 0
        // Some apps of macOS live in a sealed place, and what Applications shows is a link to them.
        var kind = !folder && meta.regular == 0 && path.hasSuffix(".app") ? Kind.application : .file
        // Asking what an ending means only helps where the item may go.
        if folder { kind = Walker.kind(AT_FDCWD, path, path, scope, ask: around.stop == nil) }
        let verdict = verdict(path, meta, kind, around, memory.disks)
        return entry(path, id, meta, kind, verdict, seen: seen, glance: folder && !verdict.care.blocks)
    }

    private func verdict(
        _ path: String, _ meta: BrisaStat, _ kind: Kind, _ around: Around, _ disks: Disks
    ) -> (risk: Risk, care: Care) {
        if let stop = around.stop { return (.protected, stop) }
        if meta.regular == 0 && meta.directory == 0 { return (.protected, Self.target(path)) }
        if let stop = stop(path, meta, disks) { return (.protected, stop) }
        var verdict = CleanupPolicy.judge(
            path, meta, kind: kind, empty: kind == .file && meta.bytes == 0, cache: scope.isCache(path), scope: scope,
            writable: around.writable, project: around.project)
        guard !verdict.care.blocks else { return verdict }
        Walker.apply(allowed(path, kind), to: &verdict)
        return verdict
    }

    /// A link stays, and one that shows a part of macOS says so.
    private static func target(_ path: String) -> Care {
        guard let real = realpath(path, nil) else { return .link }
        defer { free(real) }
        return String(cString: real).hasPrefix("/System/") ? .system : .link
    }

    /// What stops an item before any other rule: where it is.
    private func stop(_ path: String, _ meta: BrisaStat, _ disks: Disks) -> Care? {
        if Scope.inside(path, "/Volumes") { return .away }
        if Walker.excluded.contains(where: { Scope.inside(path, $0) }) { return .system }
        if scope.cloud(path) || meta.offline != 0 { return .cloud }
        return disks.devices.contains(meta.device) ? nil : .away
    }

    /// Reads the item as a scan does: its size, and whether something inside has to stay.
    public func read(_ path: String, id: Int64) -> Entry? {
        let seen = Self.now()
        var memory = memory()
        guard let first = glance(path, id: id, memory: &memory), first.glance else { return nil }
        let around = around((path as NSString).deletingLastPathComponent, &memory)
        let shelf = Single(path)
        let walker = Walker(scope: scope, db: shelf, allowed: allowed, publish: { _ in })
        try? walker.single(path, project: around.project)
        guard !Task.isCancelled else { return nil }
        guard let entry = shelf.entry else {
            return first.closed()
        }
        // A scan counts a cache file by file. Here the whole folder of an app is one item, and is cache all the same.
        var found = entry.found(id: id, seen: seen, cache: scope.isCache(path), origin: scope.cacheOwner(path))
        found.newest = walker.newest
        return found
    }

    /// Whether everything above an item still lets it go. Asked again right before it moves.
    func stops(_ path: String) -> Care? {
        var memory = memory()
        if memory.disks.isRemote(path) { return .away }
        return around((path as NSString).deletingLastPathComponent, &memory).stop
    }

    private func around(_ folder: String, _ memory: inout Memory) -> Around {
        if let known = memory.folders[folder] { return known }
        var result = Around()
        if folder != "/" {
            result = around((folder as NSString).deletingLastPathComponent, &memory)
            var meta = BrisaStat()
            if result.stop != nil {
                // Whatever stops a folder stops what is inside.
            } else if br_info(AT_FDCWD, folder, &meta) != 0 {
                result.stop = .unread
            } else if meta.directory == 0 {
                result.stop = .link
            } else if let stop = stop(folder, meta, memory.disks) {
                result.stop = stop
            } else if Walker.kind(AT_FDCWD, folder, folder, scope) != .directory {
                result.stop = .part
            } else {
                // A repository at the personal folder usually keeps settings, and says nothing about the rest.
                let mine = folder.hasPrefix(scope.home + "/")
                result.project = result.project || (mine && Walker.versioned(AT_FDCWD, folder + "/"))
            }
        }
        // A folder of the person that waits for a permission of macOS answers EPERM, which is not a locked folder. The
        // question comes when the item moves, and the rule is asked again then.
        result.writable = faccessat(AT_FDCWD, folder, W_OK | X_OK, 0) == 0 || errno == EPERM
        memory.folders[folder] = result
        return result
    }

    private func entry(
        _ path: String, _ id: Int64, _ meta: BrisaStat, _ kind: Kind, _ verdict: (risk: Risk, care: Care), seen: Int64,
        glance: Bool
    ) -> Entry {
        let ending = (path as NSString).pathExtension.lowercased()
        var entry = Entry(
            id: id, parent: 0, path: path, kind: kind, bytes: kind == .file ? max(0, meta.allocated) : 0,
            logical: meta.bytes, risk: verdict.risk, cache: scope.isCache(path), empty: kind == .file && meta.bytes == 0,
            installer: kind == .file && CleanupPolicy.installers.contains(ending), incomplete: false,
            care: verdict.care, origin: scope.cacheOwner(path), device: meta.device, inode: meta.inode,
            modified: meta.modified, changed: meta.changed, owner: meta.owner, links: meta.links)
        entry.seen = seen
        entry.glance = glance
        return entry
    }
}

/// Keeps only the item that was asked for, and forgets the rest of what a walk sees.
private final class Single: Shelf {
    private struct Mark: Hashable { let device, inode: Int64 }
    private let path: String
    private var marks = Set<Mark>()
    private(set) var entry: Entry?
    init(_ path: String) { self.path = path }
    func firstVisit(device: Int64, inode: Int64) -> Bool { marks.insert(Mark(device: device, inode: inode)).inserted }
    func insert(_ entry: Entry) { if entry.path == path { self.entry = entry } }
}

extension Scope {
    /// The whole disk of the Mac, for what is found by its name. The rules decide what may go.
    static func everything(_ home: String) -> Scope { Scope(home: home, roots: ["/"], deep: true) }
    func isCache(_ path: String) -> Bool { path.hasPrefix(caches + "/") }
    /// The first name below the caches, usually the identifier of an app.
    func cacheOwner(_ path: String) -> String {
        guard isCache(path) else { return "" }
        return path.dropFirst(caches.count + 1).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
    }
}

extension Entry {
    func found(id: Int64, seen: Int64, cache: Bool, origin: String) -> Entry {
        let risk: Risk = cache && self.risk == .high ? .moderate : risk
        return copy(id: id, seen: seen, risk: risk, care: care, incomplete: incomplete, cache: cache, origin: origin)
    }
    /// A folder that macOS did not let Brisa read stays, and says so.
    func closed() -> Entry {
        copy(id: id, seen: seen, risk: .protected, care: .unread, incomplete: true, cache: cache, origin: origin)
    }

    private func copy(
        id: Int64, seen: Int64, risk: Risk, care: Care, incomplete: Bool, cache: Bool, origin: String
    ) -> Entry {
        var entry = Entry(
            id: id, parent: 0, path: path, kind: kind, bytes: bytes, logical: logical, risk: risk, cache: cache,
            empty: empty, installer: installer, incomplete: incomplete, care: care, origin: origin, device: device,
            inode: inode, modified: modified, changed: changed, owner: owner, links: links)
        entry.seen = seen
        return entry
    }
}
