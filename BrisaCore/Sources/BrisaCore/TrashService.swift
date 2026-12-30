import FileProbe
import Foundation

public struct Outcome: Sendable, Identifiable {
    public enum State: Sendable {
        case moved, refused, stopped, restored
    }
    public let item: Entry
    public let state: State
    /// Why the item was not moved or, after an attempt to restore it, why it is still in the Trash.
    public let failure: String?
    /// macOS denied the operation, so a privacy setting may help.
    public let denied: Bool
    /// Where the system put the item. Needed to undo the operation.
    public let trashed: URL?
    public var id: Int64 { item.id }
    public var canRestore: Bool { state == .moved && trashed != nil }

    init(_ item: Entry, _ state: State, failure: String? = nil, trashed: URL? = nil, denied: Bool = false) {
        self.item = item
        self.state = state
        self.failure = failure
        self.trashed = trashed
        self.denied = denied
    }
}

public struct Review: Sendable, Identifiable {
    public let id = UUID()
    public let items: [Entry]
    public let criteria: Criteria
    public let scope: Scope
    /// When the scan began, in nanoseconds. Everything that goes was seen after it.
    let started: Int64
    public var hasApps: Bool { items.contains { $0.kind == .application } }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    /// - Parameter picked: items the person chose one by one in the explorer or in the search, which need no other reason.
    public init?(
        items: [Entry], criteria: Criteria, scope: Scope, scan: ProgressInfo, picked: Set<Int64> = []
    ) {
        let whole = scan.finished != nil && !scan.cancelled
        guard !items.isEmpty,
            items.allSatisfy({ item in
                guard item.canSelect else { return false }
                // What a search found carries its own moment, and needs no scan.
                if item.searched { return picked.contains(item.id) }
                return whole && scope.includes(item.path)
                    && (picked.contains(item.id) || !item.reasons(criteria).isEmpty)
            })
        else { return nil }
        self.items = Self.once(items)
        self.scope = scope
        self.criteria = criteria
        started = scan.started.map { Int64($0.timeIntervalSince1970 * 1e9) } ?? 0
    }

    /// One place of the disk counts once, also when the scan and the search found it. What is inside a chosen folder goes
    /// with it and is not an item of its own.
    static func once(_ items: [Entry]) -> [Entry] {
        var seen = Set<String>()
        let single = items.filter { seen.insert($0.path).inserted }
        let folders = Set(single.filter { $0.kind != .file }.map(\.path))
        guard !folders.isEmpty else { return single }
        return single.filter { item in
            var above = (item.path as NSString).deletingLastPathComponent
            while above.count > 1 {
                if folders.contains(above) { return false }
                above = (above as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    private init(_ items: [Entry], from review: Review) {
        self.items = items
        criteria = review.criteria
        scope = review.scope
        started = review.started
    }

    /// The same reviewed set without the items unmarked at the last step. Never adds anything.
    public func removing(_ ids: Set<Int64>) -> Review? {
        let rest = items.filter { !ids.contains($0.id) }
        return rest.isEmpty ? nil : Review(rest, from: self)
    }
}

public struct TrashService: Sendable {
    let allowed: ItemCheck
    let move: @Sendable (URL) throws -> URL?

    /// - Parameter move: sends one item to the Trash and returns its new location, if known.
    public init(allowed: @escaping ItemCheck, move: @escaping @Sendable (URL) throws -> URL?) {
        self.allowed = allowed
        self.move = move
    }

    /// Each item is checked again right before it is moved. Stopping keeps what was already moved
    /// and reports the rest as untouched.
    public func perform(
        _ review: Review, confirmed: Bool, appsConfirmed: Bool,
        stop: @Sendable () -> Bool = { false },
        progress: @Sendable (_ done: Int, _ item: Entry) -> Void = { _, _ in }
    ) -> [Outcome] {
        guard confirmed && (!review.hasApps || appsConfirmed) else { return [] }
        return review.items.enumerated().map { index, item in
            if stop() { return Outcome(item, .stopped, failure: "Not processed. You stopped the cleanup.") }
            progress(index, item)
            guard item.searched else { return validateAndMove(item, in: review.scope, started: review.started) }
            // Nobody walked down to it, so what is above is asked again.
            let scope = Scope.everything(review.scope.home)
            if let stop = Inspector(home: scope.home, allowed: allowed).stops(item.path) {
                return Outcome(item, .refused, failure: "The item has to stay. " + stop.text)
            }
            return validateAndMove(item, in: scope, started: item.seen)
        }
    }

    private static func finderWasHere(_ parent: Int32, _ name: String, since moment: Int64) -> Bool {
        let folder = br_child(parent, name)
        guard folder >= 0 else { return false }
        defer { close(folder) }
        var meta = BrisaStat()
        return br_info(folder, ".DS_Store", &meta) == 0 && meta.changed > moment
    }

    /// Whether nothing below this folder was created or changed after the moment, in nanoseconds.
    private static func unchanged(_ parent: Int32, _ name: String, since moment: Int64) -> Bool {
        let folder = br_child(parent, name)
        guard folder >= 0 else { return false }
        defer { close(folder) }
        guard let stream = br_stream(folder) else { return false }
        defer { closedir(stream) }
        var code: Int32 = 0
        while let pointer = br_next(stream, &code) {
            var meta = BrisaStat()
            guard let child = String(validatingCString: pointer), br_info(folder, child, &meta) == 0 else { return false }
            if child == ".DS_Store" { continue }
            guard meta.changed <= moment || (meta.directory != 0 && finderWasHere(folder, child, since: moment)) else {
                return false
            }
            if meta.directory != 0 && !unchanged(folder, child, since: moment) { return false }
        }
        return code == 0
    }

    private func validateAndMove(_ item: Entry, in scope: Scope, started: Int64) -> Outcome {
        func refuse(_ reason: String) -> Outcome { Outcome(item, .refused, failure: reason) }
        let parent = br_root((item.path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return refuse("The folder is not available or its path changed.") }
        defer { close(parent) }
        let name = item.name
        func problem() -> String? {
            var meta = BrisaStat()
            let status = br_info(parent, name, &meta)
            guard status == 0 else {
                return status == ENOENT ? "The item is no longer here." : explain(status) + "."
            }
            guard (item.kind == .file ? meta.regular : meta.directory) != 0,
                meta.device == item.device, meta.inode == item.inode
            else { return "Another item took this path after the scan." }
            let same = meta.modified == item.modified && meta.changed == item.changed && meta.bytes == item.logical
                && meta.links == item.links
            // Looking at a folder in the Finder may leave its note inside, and that alone is not a change.
            let looked = item.kind == .directory && !item.empty && Self.finderWasHere(parent, name, since: started)
            guard meta.owner == item.owner, same || looked else {
                return "The item changed after the scan. Scan again to review it."
            }
            let verdict = CleanupPolicy.judge(
                item.path, meta, kind: item.kind, empty: item.empty,
                cache: item.cache, scope: scope, writable: br_writable(parent) != 0,
                project: item.care == .project)
            return verdict.care.blocks ? "The item has to stay. " + verdict.care.text : nil
        }
        guard item.canSelect else { return refuse("The item is protected.") }
        if let reason = problem() { return refuse(reason) }
        switch allowed(item.path, item.kind) {
        case .free, .synced, .used: break
        case .open:
            return refuse(
                item.kind == .application
                    ? "The app is still open. Quit it and try again." : "The app that uses it is still open. Quit it and try again.")
        case .blocked: return refuse("The item has to stay. " + Care.system.text)
        }
        if item.kind == .directory && item.empty {
            let child = br_child(parent, name)
            guard child >= 0 else { return refuse("The folder is not accessible.") }
            defer { close(child) }
            guard let stream = br_stream(child) else {
                return refuse("Could not confirm that the folder is empty.")
            }
            defer { closedir(stream) }
            var code: Int32 = 0
            guard br_next(stream, &code) == nil && code == 0 else {
                return refuse("The folder is no longer empty or accessible.")
            }
        }
        if item.kind == .directory && !item.empty && !item.incomplete {
            // The person chose what the scan showed. Something newer inside was never seen.
            guard Self.unchanged(parent, name, since: started) else {
                return refuse("Something inside changed after the scan. Scan again to review it.")
            }
        }
        let url = URL(fileURLWithPath: item.path, isDirectory: item.kind != .file)
        // Reopen from the original path immediately before handing the URL to the system.
        let current = br_root((item.path as NSString).deletingLastPathComponent)
        guard current >= 0 else { return refuse("The path changed.") }
        defer { close(current) }
        var original = BrisaStat()
        var now = BrisaStat()
        guard br_info(parent, nil, &original) == 0, br_info(current, nil, &now) == 0,
            original.device == now.device, original.inode == now.inode, problem() == nil
        else { return refuse("The path changed during the check.") }
        do {
            return Outcome(item, .moved, trashed: try move(url))
        } catch {
            let denied = [.fileWriteNoPermission, .fileReadNoPermission].contains((error as? CocoaError)?.code)
            return Outcome(item, .refused, failure: Self.message(for: error, kind: item.kind), denied: denied)
        }
    }

    static func message(for error: Error, kind: Kind) -> String {
        let base = "Nothing was deleted. "
        switch (error as? CocoaError)?.code {
        case .fileWriteNoPermission, .fileReadNoPermission:
            return base + "macOS did not allow it. In Privacy & Security, check "
                + (kind == .application ? "App Management." : "Files and Folders.")
        case .fileNoSuchFile, .fileReadNoSuchFile: return base + "The item is no longer here."
        case .fileWriteOutOfSpace: return base + "There is not enough free space."
        case .fileWriteVolumeReadOnly: return base + "The volume is read-only."
        case .featureUnsupported: return base + "This volume has no Trash."
        default: return base + "The system refused to move it to the Trash. " + error.localizedDescription
        }
    }

    /// Puts an item back where it was. Refuses to replace anything and only touches the same file it moved.
    public static func restore(_ outcome: Outcome) -> Outcome {
        guard outcome.canRestore, let trashed = outcome.trashed else { return outcome }
        let item = outcome.item
        func keep(_ reason: String) -> Outcome {
            Outcome(item, .moved, failure: reason + " The item is still in the Trash.", trashed: trashed)
        }
        let bin = br_root(trashed.deletingLastPathComponent().path)
        defer { if bin >= 0 { close(bin) } }
        // Without Full Disk Access macOS may refuse to list the Trash and still allow moving our own item out.
        let source = bin >= 0 ? bin : AT_FDCWD
        let name = bin >= 0 ? trashed.lastPathComponent : trashed.path
        var meta = BrisaStat()
        switch br_info(source, name, &meta) {
        case 0: break
        case ENOENT: return Outcome(item, .moved, failure: "The item is no longer in the Trash.", trashed: nil)
        case EACCES, EPERM: return keep("macOS did not allow reading the Trash. Open it and use Put Back.")
        case let code: return keep(explain(code) + ".")
        }
        guard meta.device == item.device, meta.inode == item.inode else {
            return keep("The file in the Trash is not the one that was sent.")
        }
        let parent = br_root((item.path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return keep("The original folder is not available.") }
        defer { close(parent) }
        switch br_rename(source, name, parent, item.name) {
        case 0: return Outcome(item, .restored)
        case EEXIST: return keep("Another item is already in the original place.")
        case EACCES, EPERM: return keep("macOS did not allow moving the item. Open the Trash and use Put Back.")
        case let code: return keep(explain(code) + ".")
        }
    }
}
