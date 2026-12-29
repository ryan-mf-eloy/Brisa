import FileProbe
import Foundation

public enum Kind: Int, Sendable, CaseIterable {
    case file, directory, application, package
    public var label: String {
        switch self {
        case .file: "File"
        case .directory: "Folder"
        case .application: "App"
        case .package: "Package"
        }
    }
}

public enum Category: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case cache = "Cache"
    case empty = "Empty"
    case old = "Old"
    case large = "Large"
    case installer = "Installers"
    case apps = "Apps"
    public var id: Self { self }
    /// Marking every page at once is offered only where the content is regenerable, empty or an installer.
    /// Personal files and applications are always chosen page by page.
    public var allowsBulkSelection: Bool { [.cache, .empty, .installer].contains(self) }
}

public enum Risk: Int, Sendable, CaseIterable {
    case protected, moderate, high
    public var label: String {
        switch self {
        case .protected: "Protected"
        case .moderate: "Caution"
        case .high: "High risk"
        }
    }
}

/// The advice shown to the person: what can go, what deserves a look and what may hurt. `Risk` is the rule that is
/// checked before each item moves, and it never becomes looser because of the advice.
public enum Tier: Int, Sendable, CaseIterable, Identifiable {
    case recommended, check, high, protected
    public var id: Self { self }
    public var label: String {
        switch self {
        case .recommended: "Recommended"
        case .check: "Check first"
        case .high: "High risk"
        case .protected: "Protected"
        }
    }
    /// What belongs to each group, in the order of the screen.
    public var categories: [Category] {
        switch self {
        case .recommended: [.cache]
        case .check: [.installer, .empty]
        case .high: [.apps, .large, .old]
        case .protected: [.all]
        }
    }
}

public struct Criteria: Sendable, Equatable {
    public var days = 180
    public var megabytes = 500
    public var reference = Date()
    public init() {}
    var bytes: Int64 { Int64(min(1_000_000, max(1, megabytes))) * 1_000_000 }
    var cutoff: Int64 { Int64((reference.timeIntervalSince1970 - Double(min(10000, max(1, days))) * 86400) * 1e9) }
}

public struct Entry: Identifiable, Sendable, Equatable {
    public let id: Int64
    public let parent: Int64
    public let path: String
    public let kind: Kind
    public let bytes: Int64
    public let logical: Int64
    public let risk: Risk
    public let cache, empty, installer, incomplete: Bool
    /// Inside a folder under version control. Shown for reference, never offered for removal.
    public let project: Bool
    /// First folder below the cache root, usually the bundle identifier of the owner.
    public let origin: String
    let device, inode, modified, changed, owner, links: Int64
    public var name: String { path == "/" ? "Macintosh • /" : (path as NSString).lastPathComponent }
    public var date: Date? { modified > 0 ? Date(timeIntervalSince1970: Double(modified) / 1e9) : nil }
    public var type: String {
        let ext = (path as NSString).pathExtension
        return kind == .file && !ext.isEmpty ? ext.uppercased() : kind.label
    }
    public var canSelect: Bool { risk != .protected && !incomplete }
    public var tier: Tier {
        if !canSelect { return .protected }
        if cache { return .recommended }
        return installer || empty ? .check : .high
    }
    public func reasons(_ criteria: Criteria) -> [Category] {
        var result: [Category] = []
        if cache { result.append(.cache) }
        if empty { result.append(.empty) }
        if kind == .file {
            if modified > 0 && modified <= criteria.cutoff { result.append(.old) }
            if bytes >= criteria.bytes { result.append(.large) }
        }
        if installer { result.append(.installer) }
        if kind == .application { result.append(.apps) }
        return result
    }

    public var impact: String {
        if !canSelect {
            if incomplete { return "Not fully read, so it stays." }
            if links > 1 && kind == .file {
                return "Shares its space with another file."
            }
            if kind == .application {
                return "This app is open, protected or not identified."
            }
            if project {
                return "Part of a version-controlled project."
            }
            let ext = (path as NSString).pathExtension.lowercased()
            if CleanupPolicy.sensitive.contains(ext) {
                return "May hold keys or credentials."
            }
            if CleanupPolicy.partial.contains(ext) {
                return "May be a download in progress."
            }
            if cache { return "In use, protected or of unknown origin." }
            return "Its location, type, permissions or cloud sync prevent removal."
        }
        if kind == .application {
            return "Uninstalls the app. Its data stays."
        }
        if cache { return "The app may download this again." }
        if empty { return "Empty, but it may still have a purpose." }
        if installer { return "You may need to download it again." }
        return "May be personal. Check before removing."
    }
}

public struct Query: Sendable, Equatable {
    public enum Order: String, CaseIterable, Sendable {
        case size = "Size"
        case name = "Name"
        case newest = "Newest"
        case oldest = "Oldest"
    }
    public var criteria = Criteria()
    public var category = Category.all
    public var risk: Risk?
    public var tier: Tier?
    public var eligibleOnly = false
    public var text = ""
    public var order = Order.size
    public var location = ""
    /// Restricts the result to one cache folder, as returned by `FileIndex.cacheGroups`.
    public var origin = ""
    public init() {}
    /// Back to the full list. Limits chosen by the user stay, since changing them could drop marked items.
    public mutating func clearFilters() {
        category = .all
        risk = nil
        tier = nil
        eligibleOnly = false
        text = ""
        location = ""
        origin = ""
    }
}

public struct ProgressInfo: Sendable {
    public var visited: Int = 0
    public var bytes: Int64 = 0
    public var skipped = 0
    public var cacheRead = false
    public var cachePartial = false
    public var readableRoots = 0
    public var denied = 0
    public var issues: [String] = []
    public var path = ""
    public var finished: Date?
    public var cancelled = false
    public init() {}
    mutating func issue(_ path: String, _ reason: String, denied: Bool = false) {
        skipped += 1
        if denied { self.denied += 1 }
        if issues.count < 100 || (denied && self.denied == 1) {
            issues.append(path + " — " + reason)
        }
    }
}

/// Plain explanations for system errors. `strerror` is not localized.
func explain(_ code: Int32) -> String {
    switch code {
    case EACCES, EPERM: "Access denied by macOS"
    case ENOENT: "Location not found"
    case ELOOP, ENOTDIR: "The path goes through a link, which Brisa does not follow"
    case EMFILE, ENFILE: "Too many open folders"
    case ENAMETOOLONG: "Path too long"
    case EIO: "Disk read error"
    default: "System error \(code)"
    }
}

/// Comparison form for search and ordering. Names on disk may be stored decomposed, and people type composed.
func fold(_ text: String) -> String {
    if text.utf8.allSatisfy({ $0 < 0x80 }) { return text.lowercased() }
    return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        .precomposedStringWithCanonicalMapping
}

public struct Scope: Sendable {
    public let home: String
    public let roots: [String]
    public let deep: Bool
    public var caches: String { home + "/Library/Caches" }
    public init(
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        roots: [String], deep: Bool = false
    ) {
        self.home = home
        self.deep = deep
        var result: [String] = []
        for path in roots.sorted(by: { $0.count < $1.count }) where Scope.valid(path) && path != "/" {
            guard !result.contains(where: { Scope.inside(path, $0) }) else { continue }
            result.append(path)
        }
        self.roots = deep ? ["/"] : result
    }
    static func valid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && !path.contains("//")
            && !path.split(separator: "/").contains { $0 == ".." || $0 == "." }
    }
    static func inside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
    public func includes(_ path: String) -> Bool { roots.contains(where: { Self.inside(path, $0) }) }
}

public enum CleanupPolicy {
    static let packages: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "photoslibrary", "photolibrary", "musiclibrary",
        "imovielibrary", "fcpbundle", "xcodeproj", "xcworkspace", "pages", "numbers", "key", "sparsebundle",
        "backupbundle", "rtfd", "pkg", "playground",
    ]
    static let installers: Set<String> = ["dmg", "pkg", "mpkg"]
    static let reserved: Set<String> = [
        "library", "system", "applications", "backups.backupdb", "keychains",
        "mobile documents", "cloudstorage", "icloud drive", "node_modules", "application support", "preferences",
        "containers", "group containers", "mail", "messages", "onedrive", "dropbox", "google drive",
    ]
    static let sensitive: Set<String> = [
        "key", "pem", "p12", "pfx", "kdb", "kdbx", "keychain", "keychain-db", "mobileprovision", "cer", "p8",
        "ppk", "jks", "keystore", "gpg", "pgp", "asc", "ovpn", "agilekeychain", "opvault", "1pux", "wallet",
    ]
    static let partial: Set<String> = ["crdownload", "part", "partial", "download", "opdownload", "aria2"]

    static func risk(
        _ path: String, _ stat: BrisaStat, kind: Kind, empty: Bool, cache: Bool,
        scope: Scope, writable: Bool, project: Bool = false
    ) -> Risk {
        guard writable, Scope.valid(path), scope.includes(path), !scope.roots.contains(path),
            stat.owner == Int64(getuid()), stat.offline == 0, stat.regular == 0 || stat.links == 1
        else { return .protected }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent.lowercased()
        if kind == .application {
            guard ["/Applications", scope.home + "/Applications"].contains(parent),
                !name.hasPrefix("."), name != "brisa.app"
            else { return .protected }
            return .high
        }
        let ext = (name as NSString).pathExtension
        guard !project, kind == .file || (kind == .directory && empty), !sensitive.contains(ext),
            !partial.contains(ext)
        else { return .protected }
        let base = cache ? scope.caches : scope.home
        guard path.hasPrefix(base + "/") else { return .protected }
        let parts = path.dropFirst(base.count + 1).lowercased().split(separator: "/").map(String.init)
        guard parts.count >= 2,
            !parts.contains(where: { $0.hasPrefix(".") || reserved.contains($0) }),
            // The first folder of a cache is an identifier, which may end in ".app" without being a package.
            !parts.dropFirst(cache ? 1 : 0).dropLast().contains(where: {
                packages.contains(($0 as NSString).pathExtension)
            })
        else { return .protected }
        if cache {
            guard parts[0].contains("."), !parts[0].hasPrefix("com.apple."),
                !parts[0].hasPrefix("org.brisa."), kind == .file,
                !["cookies", "login data", "history", "bookmarks", "preferences"].contains(name)
            else { return .protected }
            return .moderate
        }
        let defaults = ["Downloads", "Documents", "Desktop"].map { scope.home + "/" + $0 }
        let chosen =
            !scope.deep && scope.roots.contains { $0.hasPrefix(scope.home + "/") && path.hasPrefix($0 + "/") }
        guard chosen || defaults.contains(where: { path.hasPrefix($0 + "/") }) else { return .protected }
        return empty ? .moderate : .high
    }
}
