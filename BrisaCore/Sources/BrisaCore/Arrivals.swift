import FileProbe
import Foundation

/// Decides what to check when something arrives, and when. A download comes in parts and changes its name at the end, an
/// app is a folder with thousands of files, and a folder may come whole. Each one becomes a single check, after it rests.
public struct Arrivals: Sendable {
    /// What an item looked like. Two equal looks mean that nobody is writing.
    public struct Look: Sendable, Equatable {
        let bytes, modified: Int64
        let folder: Bool
        public init?(_ path: String) {
            var info = BrisaStat()
            guard br_info(-1, path, &info) == 0, info.regular != 0 || info.directory != 0, info.offline == 0 else { return nil }
            bytes = info.bytes
            modified = info.modified
            folder = info.directory != 0
        }
        init(bytes: Int64, modified: Int64, folder: Bool = false) {
            self.bytes = bytes
            self.modified = modified
            self.folder = folder
        }
    }
    private struct Wait: Sendable {
        let first: Date
        var last: Date
        var look: Look?
    }

    public let places: [String]
    private var waiting = [String: Wait]()
    /// Seconds without any change.
    static let rest = 2.0
    /// Something that never rests is checked all the same.
    static let patience = 600.0
    static let most = 400

    public init(_ places: [String]) { self.places = places }
    public var isEmpty: Bool { waiting.isEmpty }
    public var count: Int { waiting.count }

    private static let unfinished: Set<String> = [
        "crdownload", "part", "download", "partial", "opdownload", "tmp", "temp", "aria2", "incomplete", "!ut", "bc!", "filepart", "dtapart",
    ]
    private static let bundles: Set<String> = [
        "app", "pkg", "mpkg", "framework", "appex", "plugin", "bundle", "kext", "xpc", "prefpane", "workflow", "action", "saver", "component", "vst", "vst3", "scptd",
        "photoslibrary", "xcodeproj", "xcarchive", "playground", "rtfd", "pages", "numbers", "key",
    ]

    /// The thing that a changed path belongs to: a file, or the outermost bundle that has it inside. `nil` for what is not
    /// for the person, or has not finished to arrive.
    public func item(_ path: String) -> String? {
        guard let place = places.filter({ path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return nil }
        var current = place
        for part in path.dropFirst(place.count + 1).split(separator: "/") {
            let kind = (String(part) as NSString).pathExtension.lowercased()
            if Self.unfinished.contains(kind) { return nil }
            current += "/" + part
            if Self.bundles.contains(kind) { return current }
        }
        let name = (current as NSString).lastPathComponent
        // Notes of the Finder and files that a browser is still writing.
        if [".DS_Store", ".localized", "Icon\r"].contains(name) || name.hasPrefix(".com.google.Chrome") || name.hasPrefix(".BC.T_") || name.hasPrefix("~$") { return nil }
        return current == place ? nil : current
    }

    /// - Parameters:
    ///   - folder: the path is a folder.
    ///   - new: it was created or moved here. A folder that only changed inside says nothing: its files speak for themselves.
    public mutating func note(_ path: String, folder: Bool, new: Bool, at now: Date = Date()) {
        guard let item = item(path) else { return }
        if folder && item == path && !new { return }
        // A folder that has just arrived answers for everything inside.
        var parent = (item as NSString).deletingLastPathComponent
        while places.contains(where: { parent.hasPrefix($0 + "/") }) {
            if waiting[parent] != nil {
                waiting[parent]?.last = now
                return
            }
            parent = (parent as NSString).deletingLastPathComponent
        }
        if folder && item == path { waiting = waiting.filter { !$0.key.hasPrefix(item + "/") } }
        if waiting[item] == nil { waiting[item] = Wait(first: now, last: now) } else { waiting[item]?.last = now }
        if waiting.count > Self.most { gather() }
    }

    /// Hundreds of files at once are one thing that arrived, as a project that was copied.
    private mutating func gather() {
        var joined = [String: Wait]()
        for (path, wait) in waiting {
            guard let place = places.filter({ path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }),
                let first = path.dropFirst(place.count + 1).split(separator: "/").first
            else { continue }
            let key = place + "/" + first
            let old = joined[key]
            joined[key] = Wait(first: min(old?.first ?? wait.first, wait.first), last: max(old?.last ?? wait.last, wait.last))
        }
        waiting = joined
    }

    /// What can be checked now. Each one is given only once.
    public mutating func ready(at now: Date = Date(), look: (String) -> Look? = { Look($0) }) -> [String] {
        var list = [String]()
        for (path, wait) in waiting where now.timeIntervalSince(wait.last) >= Self.rest || now.timeIntervalSince(wait.first) > Self.patience {
            guard let seen = look(path) else {
                waiting[path] = nil
                continue
            }
            // A browser keeps the name of the file with nothing inside until the end.
            if !seen.folder && seen.bytes == 0 && now.timeIntervalSince(wait.first) < Self.patience { continue }
            if wait.look == seen || now.timeIntervalSince(wait.first) > Self.patience {
                waiting[path] = nil
                list.append(path)
            } else {
                waiting[path]?.look = seen
            }
        }
        return list.sorted()
    }
}
