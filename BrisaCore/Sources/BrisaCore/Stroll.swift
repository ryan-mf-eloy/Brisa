import FileProbe
import Foundation

/// Looks for names folder by folder, near ones first. It finds what the index of macOS leaves out, as hidden folders,
/// caches and files that arrived a moment ago, and everything when that index is off. Only names are read, and no link is
/// followed.
public struct Stroll: Sendable {
    public struct Pass: Sendable {
        public var names = 0
        /// Folders that did not open.
        public var closed = 0
        /// Folders of other disks, which it left out.
        public var away = 0
        /// It stopped at the most results it may bring.
        public var full = false
        public init() {}
    }
    /// Places to begin, in order.
    let roots: [String]
    /// Folders to leave out with everything inside.
    let skip: Set<String>
    let disks: Disks

    public init(roots: [String], skip: Set<String> = [], disks: Disks) {
        self.roots = roots
        self.skip = skip
        self.disks = disks
    }

    /// Folders of the personal Library with a permission of their own. Without full access, opening each one makes macOS
    /// ask the person something.
    public static func guarded(_ home: String) -> [String] {
        let library = [
            "Accounts", "AppleMediaServices", "Autosave Information", "Biome", "Calendars", "Containers", "ContainerManager",
            "Cookies", "CoreFollowUp", "Daemon Containers", "DoNotDisturb", "DuetExpertCenter", "Group Containers", "HomeKit",
            "IdentityServices", "IntelligencePlatform", "Mail", "Messages", "Metadata/CoreSpotlight", "PersonalizationPortrait",
            "Reminders", "Safari", "Sharing", "Shortcuts", "StatusKit", "Suggestions", "Trial", "Weather",
            "com.apple.aiml.instrumentation", "Application Support/AddressBook", "Application Support/CallHistoryDB",
            "Application Support/CallHistoryTransactions", "Application Support/com.apple.TCC",
            "Application Support/Knowledge", "Application Support/MobileSync",
            "Application Support/com.apple.sharedfilelist", "Caches/com.apple.Safari", "Caches/com.apple.HomeKit",
        ]
        return library.map { "\(home)/Library/\($0)" }
    }
    /// The same for the folders that everybody uses, which one question opens.
    public static func common(_ home: String) -> [String] { ["Documents", "Desktop", "Downloads"].map { home + "/" + $0 } }

    /// - Parameters:
    ///   - limit: the most results.
    ///   - takes: whether this is one of the wanted names. It receives the name, the folder where it is and whether it
    ///     is a folder too.
    ///   - stop: whether nobody waits for the rest.
    ///   - found: a few results at a time, as they appear.
    public func look(
        limit: Int, takes: (_ name: String, _ folder: String, _ isFolder: Bool) -> Bool,
        stop: () -> Bool = { Task.isCancelled }, found: ([String]) -> Void
    ) -> Pass {
        var pass = Pass()
        var brought = 0
        var batch = [String]()
        var last = ContinuousClock.now
        func bring(_ always: Bool) {
            guard !batch.isEmpty, always || last.duration(to: .now) > .milliseconds(120) else { return }
            found(batch)
            batch = []
            last = .now
        }
        for root in roots where Scope.valid(root) {
            var queue = [root]
            var next = 0
            while next < queue.count {
                if stop() { return pass }
                let folder = queue[next]
                next += 1
                if next > 4096 {
                    queue.removeFirst(next)
                    next = 0
                }
                // Other disks are not of this Mac, and one of the network may never answer.
                guard disks.opens(folder) else {
                    pass.away += 1
                    continue
                }
                let handle = br_child(AT_FDCWD, folder)
                guard handle >= 0, let stream = br_stream(handle) else {
                    if handle >= 0 { close(handle) }
                    pass.closed += 1
                    continue
                }
                defer {
                    closedir(stream)
                    close(handle)
                }
                var isFolder: Int32 = 0
                var other: Int32 = 0
                while let pointer = br_name(stream, &isFolder, &other) {
                    pass.names += 1
                    guard other == 0, let name = String(validatingCString: pointer) else { continue }
                    let path = folder == "/" ? "/" + name : folder + "/" + name
                    if takes(name, folder, isFolder != 0) {
                        batch.append(path)
                        brought += 1
                        if brought >= limit {
                            pass.full = true
                            bring(true)
                            return pass
                        }
                    }
                    if isFolder != 0 && Self.opens(name, path) && !skip.contains(path) { queue.append(path) }
                }
                bring(false)
            }
        }
        bring(true)
        return pass
    }

    /// The inside of an app, of a package or of a history of versions is not something a person looks for.
    private static func opens(_ name: String, _ path: String) -> Bool {
        if name == ".git" || Walker.excluded.contains(path) { return false }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return true }
        let ending = name[name.index(after: dot)...].lowercased()
        guard CleanupPolicy.packages.contains(ending) else { return true }
        // Folders of apps are often called by an identifier, which may end like a package.
        return ending == "app" && Walker.kind(AT_FDCWD, path, path, .everything(""), ask: false) == .directory
    }
}
