import FileProbe
import Foundation

/// What only the running system knows about an item.
public enum ItemState: Sendable { case free, open, used, synced, blocked }
public typealias ItemCheck = @Sendable (String, Kind) -> ItemState
public protocol FileScanning: Sendable {
    func scan(
        _ scope: Scope, allowed: @escaping ItemCheck,
        progress: @escaping @Sendable (ProgressInfo) -> Void
    ) async throws -> ProgressInfo
}

extension FileIndex: FileScanning {
    public func scan(
        _ scope: Scope, allowed: @escaping ItemCheck = { _, kind in kind == .application ? .blocked : .free },
        progress: @escaping @Sendable (ProgressInfo) -> Void = { _ in }
    ) async throws -> ProgressInfo {
        guard !attempted, !scope.roots.isEmpty else { throw InventoryError.unavailable }
        attempted = true
        let walker = Walker(scope: scope, db: db, allowed: allowed, publish: progress)
        try db.run("BEGIN")
        try walker.walk()
        try db.run("DROP TABLE seen; COMMIT")
        return walker.info
    }
}

/// Where a walk leaves what it sees. A scan keeps everything in the index.
protocol Shelf {
    func firstVisit(device: Int64, inode: Int64) throws -> Bool
    func insert(_ entry: Entry) throws
}
extension Database: Shelf {}

// A single worker streams readdir directly into SQLite. File descriptors, not
// concatenated path strings, anchor the descent through each parent.
final class Walker {
    let scope: Scope
    let db: Shelf
    let allowed: ItemCheck
    let publish: @Sendable (ProgressInfo) -> Void
    var info = ProgressInfo()
    /// The last change of any file seen, in nanoseconds.
    private(set) var newest: Int64 = 0
    private var last = ContinuousClock.now
    private var devices = Set<Int64>()
    static let excluded = ["/Volumes", "/System/Volumes", "/dev", "/Network", "/net", "/home", "/.vol", "/cores"]

    init(
        scope: Scope, db: Shelf, allowed: @escaping ItemCheck,
        publish: @escaping @Sendable (ProgressInfo) -> Void
    ) {
        self.scope = scope
        self.db = db
        self.allowed = allowed
        self.publish = publish
    }

    private func error(_ path: String, code: Int32) {
        let denied = code == EACCES || code == EPERM
        info.issue(path, explain(code), denied: denied)
    }

    /// The disk that starts the Mac and the one with the personal folder. The others stay out.
    static func devices(_ scope: Scope) -> Set<Int64> {
        var result = Set<Int64>()
        for path in ["/", scope.home] {
            let fd = br_root(path)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var meta = BrisaStat()
            if br_info(fd, nil, &meta) == 0 { result.insert(meta.device) }
        }
        return result
    }

    /// One item found by its name, read by the same rules. The way down to it was not walked, so the caller says whether
    /// it is inside a project.
    func single(_ path: String, project: Bool) throws {
        devices = Self.devices(scope)
        let parent = br_root((path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return error(path, code: errno) }
        defer { close(parent) }
        let name = (path as NSString).lastPathComponent
        var meta = BrisaStat()
        let status = br_info(parent, name, &meta)
        guard status == 0 else { return error(path, code: status) }
        guard meta.regular != 0 || meta.directory != 0, devices.contains(meta.device), meta.offline == 0 else { return }
        info.visited = 1
        _ = try visit(parent, name, path, 0, meta, index: true, project: project)
    }

    func walk() throws {
        info.started = Date()
        devices = Self.devices(scope)
        for root in scope.roots {
            if Task.isCancelled { break }
            info.path = root
            publish(info)
            if Self.excluded.contains(where: { Scope.inside(root, $0) }) || scope.cloud(root) {
                info.issue(root, "Outside the supported local disk")
                continue
            }
            let fd = br_root(root)
            guard fd >= 0 else {
                error(root, code: errno)
                continue
            }
            defer { close(fd) }
            var meta = BrisaStat()
            let status = br_info(fd, nil, &meta)
            guard status == 0 else {
                error(root, code: status)
                continue
            }
            guard devices.contains(meta.device), meta.offline == 0 else {
                info.issue(root, "External volume or item not stored on this Mac")
                continue
            }
            guard try db.firstVisit(device: meta.device, inode: meta.inode) else { continue }
            info.visited += 1
            let id = Int64(info.visited)
            let before = info.skipped
            let bytes = try traverse(fd, root, id, index: true, project: false).bytes
            try add(
                id, 0, root, meta, .directory, bytes, false, false, (.protected, .system), info.skipped != before)
        }
        info.cancelled = Task.isCancelled
        info.finished = Date()
        publish(info)
    }

    /// What a folder is. A place of the disk is given by the folder where it is and its name, or by `AT_FDCWD` and its path.
    /// - Parameter ask: whether macOS may tell about endings that are not in the list.
    static func kind(_ fd: Int32, _ name: String, _ path: String, _ scope: Scope, ask: Bool = true) -> Kind {
        // Many identifiers end in ".app" or ".key". Below the cache root they name plain folders.
        let plain = (path as NSString).deletingLastPathComponent == scope.caches
        let ext = plain ? "" : (path as NSString).pathExtension.lowercased()
        if ext == "app" { return bundled(fd, name) ? .application : .directory }
        if CleanupPolicy.packages.contains(ext) { return .package }
        #if os(macOS)
            if ask && !ext.isEmpty
                && (try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]).isPackage)
                    == true
            {
                return .package
            }
        #endif
        return .directory
    }

    /// macOS apps keep `Contents`, iPhone and iPad apps keep `Wrapper`.
    private static func bundled(_ fd: Int32, _ name: String) -> Bool {
        var meta = BrisaStat()
        for part in ["Contents", "Wrapper"] where br_info(fd, name + "/" + part, &meta) == 0 {
            if meta.directory != 0 { return true }
        }
        return false
    }

    /// - Parameter place: empty for the folder that is open, or a path that ends in a slash.
    static func versioned(_ fd: Int32, _ place: String = "") -> Bool {
        var meta = BrisaStat()
        for marker in [".git", ".hg", ".svn"] where br_info(fd, place + marker, &meta) == 0 { return true }
        return false
    }

    private func traverse(_ fd: Int32, _ path: String, _ parent: Int64, index: Bool, project: Bool) throws -> (
        bytes: Int64, empty: Bool, blocked: Bool
    ) {
        guard let stream = br_stream(fd) else {
            error(path, code: errno)
            return (0, false, true)
        }
        defer { closedir(stream) }
        let initialSkipped = info.skipped
        // A repository at the home folder usually tracks settings. It must not cover everything the person has.
        let project = project || (index && path != scope.home && Self.versioned(fd))
        if scope.roots.contains(path) { info.readableRoots += 1 }
        var total: Int64 = 0
        var empty = true
        var blocked = false
        var code: Int32 = 0
        while !Task.isCancelled, let pointer = br_next(stream, &code) {
            empty = false
            guard let name = String(validatingCString: pointer) else {
                info.issue(path, "Name is not valid UTF-8")
                continue
            }
            let child = path == "/" ? "/" + name : path + "/" + name
            info.visited += 1
            if info.visited == 256 || last.duration(to: .now) > .milliseconds(150) {
                info.path = path
                publish(info)
                last = .now
            }
            if Self.excluded.contains(child) || scope.cloud(child) {
                info.issue(child, "Special volume or cloud content")
                continue
            }
            var meta = BrisaStat()
            let status = br_info(fd, pointer, &meta)
            guard status == 0 else {
                error(child, code: status)
                continue
            }
            guard meta.regular != 0 || meta.directory != 0 else { continue }
            guard devices.contains(meta.device), meta.offline == 0 else {
                info.issue(child, "Another volume or a file not downloaded")
                continue
            }
            if meta.directory != 0 || meta.links > 1 {
                guard try db.firstVisit(device: meta.device, inode: meta.inode) else { continue }
            }
            let part = try visit(fd, name, child, parent, meta, index: index, project: project)
            total += part.bytes
            blocked = blocked || part.blocked
        }
        if code != 0 { error(path, code: code) }
        if path == scope.caches {
            info.cacheRead = code == 0
            info.cachePartial = info.skipped > initialSkipped
        }
        return (total, empty && code == 0 && !Task.isCancelled, blocked)
    }

    private func visit(
        _ fd: Int32, _ name: String, _ path: String, _ parent: Int64,
        _ meta: BrisaStat, index: Bool, project: Bool
    ) throws -> (bytes: Int64, blocked: Bool) {
        let id = Int64(info.visited)
        var bytes = max(0, meta.allocated)
        var empty = meta.bytes == 0
        var kind = Kind.file
        var blocked = false
        let before = info.skipped
        if meta.directory != 0 {
            kind = Self.kind(fd, name, path, scope, ask: index)
            bytes = 0
            empty = false
            let next = br_child(fd, name)
            if next >= 0 {
                defer { close(next) }
                var actual = BrisaStat()
                if br_info(next, nil, &actual) == 0, actual.device == meta.device, actual.inode == meta.inode {
                    (bytes, empty, blocked) = try traverse(
                        next, path, id, index: index && kind == .directory, project: project)
                } else {
                    info.issue(path, "Folder changed while being read")
                }
            } else {
                error(path, code: errno)
            }
        } else {
            info.bytes += bytes
            if name != ".DS_Store" { newest = max(newest, meta.modified) }
        }
        // What is inside an app or a package goes with it and is not judged piece by piece.
        guard index else { return (bytes, meta.locked != 0) }
        let incomplete = info.skipped != before || Task.isCancelled
        let cache = path.hasPrefix(scope.caches + "/") && kind != .directory
        var verdict = CleanupPolicy.judge(
            path, meta, kind: kind, empty: empty, cache: cache, scope: scope, writable: br_writable(fd) != 0,
            project: project)
        if !verdict.care.blocks {
            if incomplete && kind != .application {
                verdict = (.protected, .unread)
            } else if blocked && kind != .file {
                verdict = (.protected, kind == .application ? .system : .contains)
            } else {
                Self.apply(allowed(path, kind), to: &verdict)
            }
        }
        try add(
            id, parent, path, meta, kind, bytes, empty && (kind == .file || kind == .directory), cache, verdict,
            incomplete)
        // An item that only cannot leave its folder goes with the folder. The others hold everything above them.
        return (bytes, verdict.care.blocks && verdict.care != .closed)
    }

    /// What only the running system knows comes after the rules, and never makes them looser.
    static func apply(_ state: ItemState, to verdict: inout (risk: Risk, care: Care)) {
        switch state {
        case .free: break
        case .open: verdict.care = .open
        case .used: if [.none, .unknown].contains(verdict.care) { verdict.care = .used }
        case .synced: verdict = (.high, .synced)
        case .blocked: verdict = (.protected, .system)
        }
    }

    private func add(
        _ id: Int64, _ parent: Int64, _ path: String, _ meta: BrisaStat, _ kind: Kind,
        _ bytes: Int64, _ empty: Bool, _ cache: Bool, _ verdict: (risk: Risk, care: Care), _ incomplete: Bool
    ) throws {
        let origin =
            cache ? path.dropFirst(scope.caches.count + 1).split(separator: "/").first.map(String.init) ?? "" : ""
        let installer =
            kind == .file && CleanupPolicy.installers.contains((path as NSString).pathExtension.lowercased())
        try db.insert(
            Entry(
                id: id, parent: parent, path: path, kind: kind, bytes: bytes, logical: meta.bytes,
                risk: verdict.risk, cache: cache, empty: empty, installer: installer, incomplete: incomplete,
                care: verdict.care, origin: origin,
                device: meta.device, inode: meta.inode, modified: meta.modified, changed: meta.changed,
                owner: meta.owner, links: meta.links))
    }
}
