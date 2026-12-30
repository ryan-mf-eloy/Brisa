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
        case .check: [.cache, .installer, .empty]
        case .high: [.apps, .large, .old, .installer, .empty]
        case .protected: [.all]
        }
    }
}

/// What makes an item special. The first ones stop the removal, because the Mac or another person would lose something.
/// The others only warn: the item is of the person, and the decision too.
public enum Care: Int, Sendable, CaseIterable {
    case none
    // Stays, whatever the person asks.
    case unread, system, tools, others, closed, account, brisa, contains, part, link, away, cloud
    // Can go, with a warning.
    case open, used, apple, unknown, secret, partial, project, hidden, synced, shared, support, admin, library, folder

    public var blocks: Bool { (Care.unread.rawValue...Care.cloud.rawValue).contains(rawValue) }

    /// One sentence for the person.
    public var text: String {
        switch self {
        case .none: ""
        case .unread: "Not fully read, so it stays. Give Brisa more access and scan again."
        case .system: "macOS needs it or keeps it locked."
        case .tools: "Outside your folders, where macOS and other programs keep what they need."
        case .others: "It belongs to another user or to the administrator."
        case .closed: "Its folder does not let anything out. Choose the folder itself."
        case .account: "Part of your account. Apps or passwords would stop working."
        case .brisa: "It is part of Brisa."
        case .contains: "Something inside has to stay. Open it and choose item by item."
        case .part: "Part of an app or of a package. Choose the whole thing."
        case .link: "A link to another place. Brisa leaves links alone."
        case .away: "On another disk. Brisa only cleans the disk of this Mac."
        case .cloud: "In a cloud folder. Remove it in the Finder, because it also leaves your other devices."
        case .open: "The app is open. Brisa asks it to quit first."
        case .used: "A program that runs in the background uses it. It may work slower or download it again."
        case .apple: "Cache of macOS or of an Apple app. It is created again, and may be slower for a while."
        case .unknown: "Brisa could not tell which app made it."
        case .secret: "May hold keys or passwords. You could lose access to something."
        case .partial: "An unfinished download. If it is still going, it will fail."
        case .project: "Part of a project with version control. Changes not sent yet would be lost."
        case .hidden: "A hidden item, usually settings of a program."
        case .synced: "Kept in the cloud. It also leaves your other devices."
        case .shared: "Another copy uses the same space, so little or nothing is freed."
        case .support: "Data of an app. It may lose settings or history."
        case .admin: "Asks for the administrator password."
        case .library: "Everything inside goes too, like photos or projects."
        case .folder: "The whole folder goes, with everything inside."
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
    public let care: Care
    /// First folder below the cache root, usually the bundle identifier of the owner.
    public let origin: String
    let device, inode, modified, changed, owner, links: Int64
    /// When a search read it, in nanoseconds. Zero for what a scan found, which has the time of the scan.
    var seen: Int64 = 0
    /// Known only from the outside: nothing inside was read yet, so its size is missing and it cannot go.
    public internal(set) var glance = false
    /// The last change of a file inside a folder that a search read, in nanoseconds. The folder itself only changes when
    /// something enters or leaves it.
    var newest: Int64 = 0
    /// Found by its name, and not by a scan.
    public var searched: Bool { seen > 0 }
    public var name: String { path == "/" ? "Macintosh • /" : (path as NSString).lastPathComponent }
    public var date: Date? {
        // The files of an app have the dates of who made it, and its folder has the date it arrived.
        let last = kind != .application && newest > 0 ? newest : modified
        return last > 0 ? Date(timeIntervalSince1970: Double(last) / 1e9) : nil
    }
    public var type: String {
        let ext = (path as NSString).pathExtension
        return kind == .file && !ext.isEmpty ? ext.uppercased() : kind.label
    }
    /// The size of an app may be partly hidden and it still goes as one thing. A folder may hide something that stays.
    public var canSelect: Bool { mayGo && !glance }
    /// Whether the rules let it go. What is inside a folder may still say no.
    public var mayGo: Bool { risk != .protected && (!incomplete || kind == .application) }
    public var tier: Tier {
        if !mayGo { return .protected }
        if cache { return care == .none ? .recommended : .check }
        // A sensitive or shared item is never just a leftover, even when it is empty.
        return (installer || empty || care == .partial) && [.none, .partial].contains(care) ? .check : .high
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
        if incomplete { return Care.unread.text }
        if kind == .application && !care.blocks {
            return "Uninstalls the app. Its data stays." + (care == .none ? "" : " " + care.text)
        }
        if care != .none { return care.text }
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
    public var started: Date?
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
    public static func valid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("\0") && !path.contains("//")
            && !path.split(separator: "/").contains { $0 == ".." || $0 == "." }
    }
    static func inside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
    public func includes(_ path: String) -> Bool { roots.contains(where: { Self.inside(path, $0) }) }
    /// Folders that another service fills. What is in them may not be on this Mac.
    func cloud(_ path: String) -> Bool {
        path.hasSuffix(".icloud") || Self.inside(path, home + "/Library/CloudStorage")
            || Self.inside(path, home + "/Library/Mobile Documents")
    }
}

/// The rule that decides what may leave. It keeps what the Mac, the account or another person needs. Everything else is
/// of the person: it can be chosen, and what deserves a warning says why.
public enum CleanupPolicy {
    static let packages: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "photoslibrary", "photolibrary", "musiclibrary",
        "imovielibrary", "fcpbundle", "xcodeproj", "xcworkspace", "pages", "numbers", "key", "sparsebundle",
        "backupbundle", "rtfd", "pkg", "playground",
    ]
    static let installers: Set<String> = ["dmg", "pkg", "mpkg"]
    static let sensitive: Set<String> = [
        "key", "pem", "p12", "pfx", "kdb", "kdbx", "keychain", "keychain-db", "mobileprovision", "cer", "p8",
        "ppk", "jks", "keystore", "gpg", "pgp", "asc", "ovpn", "agilekeychain", "opvault", "1pux", "wallet",
    ]
    static let partial: Set<String> = ["crdownload", "part", "partial", "download", "opdownload", "aria2"]
    static let libraries: Set<String> = [
        "photoslibrary", "photolibrary", "musiclibrary", "imovielibrary", "fcpbundle", "sparsebundle", "backupbundle",
    ]
    static let synced: Set<String> = ["onedrive", "dropbox", "google drive", "icloud drive"]
    static let secrets: Set<String> = [".ssh", ".gnupg", ".aws", ".kube", ".password-store"]
    /// Folders macOS creates for each person. What is inside can go, the folder itself cannot.
    static let standard: Set<String> = [
        "library", "desktop", "documents", "downloads", "movies", "music", "pictures", "public", "applications", ".trash",
    ]
    /// The only parts of the personal Library where something can be chosen. The others hold passwords, mail, messages,
    /// settings and what macOS itself writes.
    static let open: Set<String> = ["caches", "logs", "developer", "application support"]
    /// Names Apple uses in Application Support without its prefix.
    static let appleSupport: Set<String> = [
        "addressbook", "callhistorydb", "callhistorytransactions", "clouddocs", "crashreporter", "dock", "facetime",
        "icloud", "knowledge", "networkserviceproxy", "syncservices", "accounts", "biome", "fileprovider", "animoji",
        "contactsd", "controlcenter", "diskimages", "homeenergyd", "icdd", "identityservicesd", "locationaccessstored",
        "spotlight",
    ]

    static func judge(
        _ path: String, _ stat: BrisaStat, kind: Kind, empty: Bool, cache: Bool,
        scope: Scope, writable: Bool, project: Bool = false
    ) -> (risk: Risk, care: Care) {
        let care = care(path, stat, kind: kind, empty: empty, scope: scope, writable: writable, project: project)
        if care.blocks { return (.protected, care) }
        return (cache || (empty && care == .none) ? .moderate : .high, care)
    }

    private static func care(
        _ path: String, _ stat: BrisaStat, kind: Kind, empty: Bool, scope: Scope, writable: Bool, project: Bool
    ) -> Care {
        guard Scope.valid(path), scope.includes(path), !scope.roots.contains(path), stat.locked == 0 else {
            return .system
        }
        let mine = stat.owner == Int64(getuid())
        let name = (path as NSString).lastPathComponent.lowercased()
        let applications = path.hasPrefix("/Applications/")
        if kind == .application, applications || path.hasPrefix(scope.home + "/Applications/") {
            if name == "brisa.app" { return .brisa }
            // Apps from the App Store and from some installers belong to the administrator, who may remove them.
            return mine && writable ? .none : applications ? .admin : .others
        }
        guard path.hasPrefix(scope.home + "/") else {
            // Extras beside an app, as manuals and samples. Outside, the disk belongs to macOS and to installed tools.
            guard applications else { return outside(path, scope.home) }
            return mine && writable ? (kind == .directory && !empty ? .folder : .none) : .others
        }
        guard mine else { return .others }
        guard writable else { return .closed }
        let parts = path.dropFirst(scope.home.count + 1).lowercased().split(separator: "/").map(String.init)
        if parts.count == 1 && standard.contains(parts[0]) { return .account }
        if parts[0] == ".trash" { return .system }
        if parts[0] == "library" {
            guard parts.count >= 3 else { return .account }
            guard open.contains(parts[1]) else { return Leftovers.care(parts) }
            let owner = parts[2]
            // The quarantine, what the person trusts and the record of health are in the second one.
            if owner.hasPrefix("org.brisa.") || (owner == "brisa" && parts[1] == "application support") { return .brisa }
            switch parts[1] {
            case "caches":
                if kind == .directory && !empty { return .folder }
                if Leftovers.isSystem(owner) { return .apple }
                let private_ = ["cookies", "login data", "history", "bookmarks", "preferences"].contains(name)
                return owner.contains(".") && parts.count >= 4 && !private_ ? .none : .unknown
            case "application support":
                return Leftovers.isSystem(owner) || appleSupport.contains(owner) ? .account : .support
            default: return kind == .directory && !empty ? .folder : .none
            }
        }
        let ext = (name as NSString).pathExtension
        if sensitive.contains(ext) && kind != .package || parts.contains(where: secrets.contains) { return .secret }
        if parts.contains(where: synced.contains) { return .synced }
        if project { return .project }
        if kind == .file && partial.contains(ext) { return .partial }
        if parts.contains(where: { $0.hasPrefix(".") }) { return .hidden }
        if stat.regular != 0 && stat.links > 1 { return .shared }
        if kind == .package && libraries.contains(ext) { return .library }
        if kind == .package || (kind == .directory && !empty) { return .folder }
        return .none
    }

    /// What is outside the personal folder stays, and this says whose it is.
    private static func outside(_ path: String, _ home: String) -> Care {
        if Scope.inside(home, path) { return path == home ? .account : .system }
        if path.hasPrefix("/Users/") { return .others }
        let shared = ["/usr/local", "/opt", "/Library", "/private"].contains { Scope.inside(path, $0) }
        return shared && !Scope.inside(path, "/Library/Apple") ? .tools : .system
    }
}
