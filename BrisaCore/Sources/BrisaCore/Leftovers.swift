import FileProbe
import Foundation

/// What an app keeps in the personal Library. Removing an app does not take it, and Brisa only shows it when the person
/// asks. A name has to carry the identifier of the app, or be exactly its name in the folders where apps use it.
public struct Leftover: Sendable, Equatable {
    public enum Part: String, Sendable, CaseIterable {
        case cache = "Cache"
        case support = "App data"
        case settings = "Settings"
        case state = "Windows left open"
        case web = "Web data"
        case logs = "Logs"
        case start = "Opens at login"
    }
    public let path: String
    public let part: Part
}

/// What was found, and the folders that did not open. Without them, nobody can say that nothing was left.
public struct Remainder: Sendable, Equatable {
    public var items = [Leftover]()
    /// Names of folders of the Library.
    public var closed = [String]()
    public init() {}
}

public enum Leftovers {
    /// Folders of the Library where the name of an item says which app it belongs to.
    private static let places: [(folder: String, part: Leftover.Part, byName: Bool)] = [
        ("Caches", .cache, true), ("Application Support", .support, true), ("Containers", .support, false),
        ("Group Containers", .support, false), ("Application Scripts", .support, false), ("Preferences", .settings, false),
        ("Preferences/ByHost", .settings, false), ("Saved Application State", .state, false),
        ("HTTPStorages", .web, false), ("WebKit", .web, false), ("Cookies", .web, false), ("Logs", .logs, true),
        ("LaunchAgents", .start, false),
    ]
    /// Folders outside the open ones where the item of a single app may go.
    static let settings: Set<String> = [
        "preferences", "saved application state", "httpstorages", "webkit", "cookies", "containers", "group containers",
        "application scripts", "launchagents",
    ]
    private static let endings = [".plist", ".savedstate", ".binarycookies", ".lockfile"]

    /// Whose item this is. Endings go away, and so does the number of this Mac that some settings carry.
    static func owner(_ name: String) -> String {
        var name = name.lowercased()
        for ending in endings where name.hasSuffix(ending) { name.removeLast(ending.count) }
        if let dot = name.lastIndex(of: "."), UUID(uuidString: String(name[name.index(after: dot)...])) != nil {
            name = String(name[..<dot])
        }
        return name
    }

    /// The app that an item of the Library belongs to, when its first name is an identifier.
    /// - Parameter parts: the path below the Library.
    public static func owner(inside parts: [String]) -> String? {
        guard parts.count >= 2 else { return nil }
        let host = parts.count >= 3 && parts[0].lowercased() == "preferences" && parts[1].lowercased() == "byhost"
        let owner = owner(parts[host ? 2 : 1])
        return owner.contains(".") ? owner : nil
    }

    /// Parts of macOS that do not say Apple in their identifier: Shortcuts, which Apple bought, the TV app and what comes
    /// from open projects.
    private static let system = ["is.workflow", "tvappservices", "org.cups", "edu.mit.kerberos", "com.tcltk"]
    static func isSystem(_ owner: String) -> Bool {
        let whole = "." + owner + "."
        return whole.contains(".apple.") || system.contains { whole.contains("." + $0 + ".") }
    }

    /// An identifier of an app that did not come with macOS.
    static func foreign(_ owner: String) -> Bool {
        owner.split(separator: ".").count >= 2 && !owner.hasPrefix(".") && !isSystem(owner)
    }

    /// Passwords, mail, messages and what macOS writes stay closed. The item of one app may go, whole and alone.
    static func care(_ parts: [String]) -> Care {
        let place = parts.count >= 4 && parts[1] == "preferences" && parts[2] == "byhost" ? 3 : 2
        guard settings.contains(parts[1]), parts.count > place else { return .account }
        let owner = owner(parts[place])
        guard foreign(owner) else { return .account }
        if (owner + ".").contains("org.brisa.") { return .brisa }
        return parts.count == place + 1 ? .support : .closed
    }

    /// - Parameters:
    ///   - ids: the identifier of the app and those of the parts inside it, as extensions.
    ///   - names: how the app is called, without the extension.
    ///   - groups: folders it shares with other apps of the same company, as the app declares them.
    ///   - others: identifiers of the other apps of this Mac. What belongs to one of them is not of this app.
    ///   - taken: names of the other apps. A name that two apps have says nothing about whose a folder is.
    public static func find(
        ids: [String], names: [String], groups: [String] = [], others: Set<String> = [], taken: Set<String> = [],
        home: String
    ) -> Remainder {
        let own = ids.map { $0.lowercased() }.filter { $0.contains(".") }
        let others = Set(others.map { $0.lowercased() }).subtracting(own)
        let called = Set(names.map(fold)).subtracting(taken.map(fold)).filter { $0.count > 2 && !$0.hasPrefix(".") }
        let shared = Set(groups.map { $0.lowercased() })
        /// How much of the name an identifier explains.
        func depth(_ ids: some Sequence<String>, _ owner: String) -> Int {
            ids.lazy.filter { owner == $0 || owner.hasPrefix($0 + ".") || owner.hasSuffix("." + $0) }.map(\.count).max() ?? 0
        }
        /// Another version of an app often continues the identifier of the first one, and then the item is of the other.
        func belongs(_ owner: String) -> Bool {
            let mine = depth(own, owner)
            return mine > 0 && mine >= depth(others, owner)
        }
        var result = [Leftover]()
        var closed = [String]()
        /// The names in a folder of the Library. One that is not there has nothing, and one that does not open may have.
        func list(_ folder: String) -> [String] {
            let names = Self.list(home + "/Library/" + folder)
            if names == nil && !closed.contains(folder) { closed.append(folder) }
            return names ?? []
        }
        for place in places {
            let folder = home + "/Library/" + place.folder
            for name in list(place.folder) {
                let owner = owner(name)
                let mine = place.folder == "Group Containers" && shared.contains(owner)
                guard mine || belongs(owner) || (place.byName && called.contains(fold(name))) else { continue }
                result.append(Leftover(path: folder + "/" + name, part: place.part))
            }
        }
        // Some companies keep one folder for all of their apps, with one inside for each.
        for id in own {
            let parts = id.split(separator: ".").map(String.init)
            guard parts.count >= 3, parts[1] != "apple" else { continue }
            for root in ["Application Support", "Caches", "Logs"] {
                let part: Leftover.Part = root == "Caches" ? .cache : root == "Logs" ? .logs : .support
                let last = parts.dropFirst(2).joined(separator: ".")
                for company in list(root) where fold(company) == parts[1] {
                    let folder = root + "/" + company
                    guard isFolder(home + "/Library/" + folder) else { continue }
                    for name in list(folder) where called.contains(fold(name)) || last == fold(name) {
                        result.append(Leftover(path: home + "/Library/" + folder + "/" + name, part: part))
                    }
                }
            }
        }
        var seen = Set<String>()
        var answer = Remainder()
        answer.items = result.filter { seen.insert($0.path).inserted }
        answer.closed = closed
        return answer
    }

    private static func isFolder(_ path: String) -> Bool {
        var meta = BrisaStat()
        return br_info(AT_FDCWD, path, &meta) == 0 && meta.directory != 0
    }

    /// - Returns: nil for a folder that is there and could not be read to the end.
    private static func list(_ folder: String) -> [String]? {
        let handle = br_root(folder)
        guard handle >= 0 else { return errno == ENOENT ? [] : nil }
        defer { close(handle) }
        guard let stream = br_stream(handle) else { return nil }
        defer { closedir(stream) }
        var names = [String]()
        var code: Int32 = 0
        while let pointer = br_next(stream, &code) { if let name = String(validatingCString: pointer) { names.append(name) } }
        return code == 0 ? names.sorted() : nil
    }
}
