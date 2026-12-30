import AppKit
import BrisaCore
import Observation
import os

// Values captured on the main actor. No NSWorkspace objects cross into the scanner.
struct AppPolicy: Sendable {
    let active: Set<String>
    /// The ones that Brisa may ask to quit. The others go on in the background whatever happens to their cache.
    let askable: Set<String>
    let paths: Set<String>
    /// Every folder with an open app somewhere inside.
    let parents: Set<String>
    let caches: String
    @MainActor init(caches: String) {
        let running = NSWorkspace.shared.runningApplications
        active = Set(running.compactMap { $0.bundleIdentifier?.lowercased() })
        askable = Set(running.filter(Self.asks).compactMap { $0.bundleIdentifier?.lowercased() })
        let paths = Set(running.compactMap { $0.bundleURL?.path })
        self.paths = paths
        var parents = Set<String>()
        for path in paths {
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > 1, parents.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
        }
        self.parents = parents
        self.caches = caches
    }

    func state(_ path: String, _ kind: Kind) -> ItemState {
        if kind == .application {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            for component in ["Contents", "Contents/Info.plist"] {
                let values = try? url.appendingPathComponent(component).resourceValues(forKeys: [.isSymbolicLinkKey])
                if values?.isSymbolicLink == true { return .blocked }
            }
            let id = Bundle(url: url)?.bundleIdentifier?.lowercased()
            if path == Bundle.main.bundleURL.path || (id != nil && id == Bundle.main.bundleIdentifier?.lowercased()) {
                return .blocked
            }
            return paths.contains(path) || parents.contains(path) || id.map(active.contains) == true ? .open : .free
        }
        if parents.contains(path) { return .open }
        if let key = Self.owner(path, caches: caches) {
            if askable.contains(where: { Self.owns($0, key) }) { return .open }
            if active.contains(where: { Self.owns($0, key) }) { return .used }
            if path.hasPrefix(caches + "/") { return .free }
        }
        // Removing a synchronized file here also removes it from the other devices.
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
        return values?.isUbiquitousItem == true ? .synced : .free
    }

    static func owns(_ app: String, _ cache: String) -> Bool { cache == app || cache.hasPrefix(app + ".") }

    /// The app that the Library says is the owner of an item, by the name of its folder or of its settings.
    /// - Parameter root: the folder of caches of the person.
    static func owner(_ path: String, caches root: String) -> String? {
        if path.hasPrefix(root + "/") {
            return path.dropFirst(root.count + 1).split(separator: "/").first?.lowercased()
        }
        let library = (root as NSString).deletingLastPathComponent
        guard path.hasPrefix(library + "/") else { return nil }
        return Leftovers.owner(inside: path.dropFirst(library.count + 1).split(separator: "/", maxSplits: 3).map(String.init))
    }

    /// Apps with a place in the Dock, and menu bar apps that did not come with macOS.
    @MainActor private static func asks(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier?.lowercased() ?? ""
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier, id != "com.apple.finder" else { return false }
        return app.activationPolicy == .regular || (app.activationPolicy == .accessory && !id.hasPrefix("com.apple."))
    }

    /// Open apps that hold something of the list, to be asked to quit. The ones of macOS itself never quit because of a
    /// cache.
    /// - Parameter root: the folder of caches, where the first name below is the one of the app.
    @MainActor static func holders(of items: [Entry], caches root: String) -> [NSRunningApplication] {
        let bundles = items.filter { $0.kind != .file }.map(\.path)
        let caches = Set(items.compactMap { owner($0.path, caches: root) })
        guard !bundles.isEmpty || !caches.isEmpty else { return [] }
        return NSWorkspace.shared.runningApplications.filter { app in
            let id = app.bundleIdentifier?.lowercased() ?? ""
            let path = app.bundleURL?.path ?? ""
            let own = app.processIdentifier == ProcessInfo.processInfo.processIdentifier || id == "com.apple.finder"
            // An app that goes away has to end, even one without a window.
            if !own && bundles.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
            return asks(app) && !id.isEmpty && caches.contains { owns(id, $0) }
        }
    }
}

/// Open apps are read again for each application and at most once per second for cache files, so that
/// thousands of small files do not keep the main thread busy.
private final class LivePolicy: Sendable {
    private let caches: String
    private let last = OSAllocatedUnfairLock<(policy: AppPolicy, time: ContinuousClock.Instant)?>(initialState: nil)
    init(caches: String) { self.caches = caches }

    func state(_ path: String, _ kind: Kind) -> ItemState {
        if kind != .application, let recent = last.withLock({ $0 }), recent.time.duration(to: .now) < .seconds(1) {
            return recent.policy.state(path, kind)
        }
        let caches = caches
        let policy = DispatchQueue.main.sync { MainActor.assumeIsolated { AppPolicy(caches: caches) } }
        last.withLock { $0 = (policy, .now) }
        return policy.state(path, kind)
    }
}

@MainActor @Observable
final class LibraryModel {
    static let bulkLimit = 50_000
    let home: String
    private let isolated: Bool
    /// Suggested folders. `~/Applications` is optional on macOS, so only existing ones are offered.
    var defaults: [String] {
        let list = [home + "/Library/Caches", home + "/Downloads"] + (isolated ? [] : ["/Applications"])
        return list + [home + "/Applications"].filter { FileManager.default.fileExists(atPath: $0) }
    }
    var extra = [String]()
    var chosen = Set<String>()
    var deep = false
    var scope: Scope?
    var db: FileIndex?
    var status = ProgressInfo()
    var started = Date()
    var busy = false
    var cancelling = false
    var errorText: String?
    var cache: [Int64]?
    /// Everything that can be reviewed after the last analysis, before any filter.
    var overview: Tally?
    /// The same content by advice and category, and the apps that keep the most cache that can go.
    private(set) var tiers = [Tier: [BrisaCore.Category: Tally]]()
    private(set) var owners = [CacheGroup]()
    var trail = [Entry]()
    var query = Query() {
        didSet {
            guard query.criteria != oldValue.criteria else { return }
            let kept = selected.filter { picked.contains($0.key) || !$0.value.reasons(query.criteria).isEmpty }
            let dropped = selected.count - kept.count
            guard dropped > 0 else { return }
            selected = kept
            places = Dictionary(kept.values.map { ($0.path, $0.id) }, uniquingKeysWith: { first, _ in first })
            selectedBytes = kept.values.reduce(0) { $0 + $1.bytes }
            selectedTiers = kept.values.reduce(into: [:]) { $0[$1.tier, default: 0] += 1 }
            markedOrigins = Self.origins(kept.values)
            notice =
                dropped == 1
                ? "1 item left the selection. It is outside the new limits."
                : "\(Fmt.count(dropped)) items left the selection. They are outside the new limits."
        }
    }
    private(set) var selected = [Int64: Entry]()
    private(set) var selectedBytes: Int64 = 0
    /// Marked items by advice, so that the bar says at once how careful the selection is.
    private(set) var selectedTiers = [Tier: Int]()
    /// Items chosen one by one in the explorer and in the search. They need no other reason to go.
    private(set) var picked = Set<Int64>()
    /// The same item may come from the scan and from the search, with a number in each. Its place says that it is one.
    private var places = [String: Int64]()
    /// Marked files per cache folder, kept up to date so that large selections stay cheap to draw.
    private(set) var markedOrigins = [String: Int]()
    /// A short message about the selection. Cleared on the next change.
    var notice: String?

    var cleaning = false
    var stopping = false
    var restoring = false
    var moveDone = 0
    var moveTotal = 0
    var moveName = ""
    var report = [Outcome]()
    /// After the Trash was emptied from here nothing can come back.
    private(set) var emptied = false
    private(set) var emptying = false
    var emptyProblem: String?
    /// Items in the Trash, when the Finder may tell.
    private(set) var bin: Int?
    var scanID = UUID()
    private var task: Task<Void, Never>?
    private var cleanup: Task<[Outcome], Never>?

    init(home: String? = nil) {
        var folder = home
        #if DEBUG
            // Lets the interface tests run against disposable files. Not compiled into Release.
            folder = folder ?? ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        isolated = folder != nil
        self.home = folder ?? FileManager.default.homeDirectoryForCurrentUser.path
        chosen = Set(defaults.filter { $0 != self.home + "/Applications" })
    }
    var hasResults: Bool { db != nil && !busy && status.finished != nil && status.readableRoots > 0 }
    var canReview: Bool { hasResults && !cleaning && !status.cancelled }
    /// A search needs no scan. What it finds can be chosen at any moment, and only waits for other work to end.
    var canChoose: Bool { !cleaning && !restoring && !emptying }
    var cacheTotal: Int64? { cache?.reduce(0, +) }
    /// File sizes on a live system drift quickly. After this interval the interface suggests a new analysis.
    func isStale(at date: Date = Date()) -> Bool {
        status.finished.map { date.timeIntervalSince($0) >= 900 } ?? false
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.prompt = "Add to scan"
        panel.message = "Choose folders on this Mac. Nothing is read until you start the scan."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        errorText = nil
        for url in urls {
            let values = try? url.resourceValues(forKeys: [
                .volumeIsLocalKey, .canonicalPathKey, .isSymbolicLinkKey, .isDirectoryKey,
            ])
            // The canonical form avoids system aliases such as /var, which the scanner refuses as links.
            guard let values, values.isSymbolicLink != true, values.isDirectory == true,
                let path = values.canonicalPath
            else {
                errorText = "“\(url.lastPathComponent)” is a link or is not accessible. Choose the original folder."
                continue
            }
            guard path != "/", !path.hasPrefix("/Volumes/"), !path.hasPrefix("/System/Volumes/"),
                values.volumeIsLocal == true
            else {
                errorText =
                    "Choose a folder on the startup disk. For the whole disk, use Deep scan."
                continue
            }
            if !defaults.contains(path) && !extra.contains(path) { extra.append(path) }
            chosen.insert(path)
        }
    }

    func removeExtra(_ path: String) {
        extra.removeAll { $0 == path }
        chosen.remove(path)
    }

    /// - Parameter keep: what the person found by name does not depend on a scan, and stays chosen when one begins.
    func reset(keep: Bool = false) {
        guard !busy && !cleaning else { return }
        let found = keep ? selected.values.filter(\.searched) : []
        db = nil
        status = ProgressInfo()
        cache = nil
        overview = nil
        tiers = [:]
        owners = []
        trail = []
        unmarkAll()
        query = Query()
        for item in found { pick(item, true) }
        notice = nil
        report = []
        emptied = false
        emptyProblem = nil
        scope = nil
        scanID = UUID()
        errorText = nil
    }

    func scan() {
        guard !busy && !cleaning && !restoring else { return }
        reset(keep: true)
        let roots = Scope(home: home, roots: Array(chosen), deep: deep)
        let policy = AppPolicy(caches: roots.caches)
        let id = scanID
        scope = roots
        busy = true
        started = Date()
        task = Task(priority: .utility) { [self] in
            defer {
                busy = false
                cancelling = false
                task = nil
            }
            do {
                let index = try FileIndex()
                let result = try await index.scan(roots, allowed: { path, kind in policy.state(path, kind) }) {
                    [weak self] value in
                    Task { @MainActor [weak self] in
                        if let self, self.scanID == id && self.busy && self.status.finished == nil {
                            self.status = value
                        }
                    }
                }
                status = result
                db = index
                if result.readableRoots == 1 {
                    let roots = try await index.children(0)
                    if roots.count == 1 { trail = roots.items }
                }
                if cancelling { status.cancelled = true }
                if !status.cancelled {
                    if result.cacheRead { cache = try await index.cacheBreakdown(root: roots.caches) }
                    overview = try await index.summary(query)[.all]
                    tiers = try await index.tiers(query)
                    var recommended = query
                    recommended.tier = .recommended
                    owners = try await index.cacheGroups(recommended)
                }
                if cancelling {
                    status.cancelled = true
                    cache = nil
                    overview = nil
                    tiers = [:]
                    owners = []
                }
                if result.readableRoots == 0 && !status.cancelled {
                    errorText =
                        "None of the chosen folders could be read. Open “skipped” in Storage to see why."
                }
                query.criteria.reference = Date()
            } catch {
                db = nil
                errorText = error.localizedDescription
            }
        }
    }

    func cancel() {
        cancelling = true
        task?.cancel()
    }

    // MARK: Selection

    /// Whether this item is chosen, wherever it was chosen.
    func holds(_ item: Entry) -> Bool { places[item.path] != nil }

    func select(_ item: Entry, _ value: Bool) { select([item], value) }

    func select(_ items: [Entry], _ value: Bool) {
        guard canChoose else { return }
        notice = nil
        // What is inside a chosen folder already goes with it.
        let folders = selected.values.filter { $0.kind == .directory && !$0.empty }.map(\.path)
        for item in items where item.searched || canReview {
            if !value {
                remove(item)
                continue
            }
            guard item.canSelect, places[item.path] == nil,
                picked.contains(item.id) || !item.reasons(query.criteria).isEmpty
            else { continue }
            if let folder = folders.first(where: { item.path.hasPrefix($0 + "/") }) {
                notice = "It goes with “\((folder as NSString).lastPathComponent)”, which is already selected."
                continue
            }
            selected[item.id] = item
            places[item.path] = item.id
            count(item, 1)
        }
    }

    /// The one that was chosen leaves, with the number it had.
    private func remove(_ item: Entry) {
        guard let id = places.removeValue(forKey: item.path), let old = selected.removeValue(forKey: id) else { return }
        picked.remove(id)
        count(old, -1)
    }
    private func count(_ item: Entry, _ sign: Int) {
        selectedBytes += Int64(sign) * item.bytes
        selectedTiers[item.tier, default: 0] += sign
        if !item.origin.isEmpty { markedOrigins[item.origin, default: 0] += sign }
    }

    /// Any item of the explorer or of the search that the Mac does not need, whole folders included.
    func pick(_ item: Entry, _ value: Bool) {
        guard item.searched ? canChoose : canReview, item.canSelect || !value else { return }
        if value {
            if item.kind != .file { select(selected.values.filter { $0.path.hasPrefix(item.path + "/") }, false) }
            picked.insert(places[item.path] ?? item.id)
        }
        select(item, value)
        if places[item.path] == nil { picked.remove(item.id) }
    }

    private static func origins(_ items: some Sequence<Entry>) -> [String: Int] {
        items.reduce(into: [:]) { if !$1.origin.isEmpty { $0[$1.origin, default: 0] += 1 } }
    }

    func unmarkAll() {
        selected = [:]
        selectedBytes = 0
        selectedTiers = [:]
        markedOrigins = [:]
        picked = []
        places = [:]
        notice = nil
    }

    /// Marks every item allowed by the filter, on all pages. Only for categories without personal files.
    func markAll(_ filter: Query) async {
        guard filter.category.allowsBulkSelection, let index = db else { return }
        do {
            // What deserves care is chosen one by one.
            let items = try await index.eligible(filter, limit: Self.bulkLimit).filter { $0.tier != .high }
            guard db === index else { return }
            select(items, true)
            if items.count == Self.bulkLimit {
                notice = "The largest \(Fmt.count(Self.bulkLimit)) items are selected. Repeat after this cleanup."
            }
        } catch { errorText = error.localizedDescription }
    }

    /// Marks what the person asked for with one click: only files that apps create again.
    func markRecommended() async {
        var filter = Query()
        filter.criteria = query.criteria
        filter.tier = .recommended
        filter.category = .cache
        await markAll(filter)
    }

    func unmark(origin: String) {
        select(selected.values.filter { $0.origin == origin }, false)
    }

    // MARK: Cleaning

    func review() -> Review? {
        guard canChoose, !busy else { return nil }
        // Without a scan everything chosen came from the search, which carries its own moment.
        let review = Review(
            items: selected.values.sorted { $0.path < $1.path }, criteria: query.criteria,
            scope: scope ?? Scope(home: home, roots: []), scan: status, picked: picked)
        if review == nil { notice = "This selection can no longer be confirmed. Select the items again." }
        return review
    }

    func clean(_ review: Review, appsConfirmed: Bool, monitor: Monitor) {
        guard canChoose, !busy, !review.hasApps || appsConfirmed, !review.items.isEmpty,
            review.items.allSatisfy({ selected[$0.id] == $0 })
        else { return }
        cleaning = true
        stopping = false
        moveDone = 0
        moveTotal = review.items.count
        moveName = ""
        let policy = LivePolicy(caches: review.scope.caches)
        let holders = AppPolicy.holders(of: review.items, caches: review.scope.caches).map(\.processIdentifier)
        // Enough updates for a smooth bar without flooding the interface in large batches.
        let step = max(1, review.items.count / 500)
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.quit(holders)
            let service = TrashService(
                allowed: { path, kind in policy.state(path, kind) },
                move: { url in try Mover.move(url) })
            return service.perform(
                review, confirmed: true, appsConfirmed: appsConfirmed, stop: { Task.isCancelled },
                progress: { [weak self] done, item in
                    guard done.isMultiple(of: step) else { return }
                    let name = item.name
                    Task { @MainActor [weak self] in
                        guard let self, self.cleaning, done >= self.moveDone else { return }
                        self.moveDone = done
                        self.moveName = name
                    }
                })
        }
        cleanup = work
        let began = ContinuousClock.now
        Task {
            let result = await work.value
            // A small batch ends before the eye can follow it. The items are already in the Trash by now.
            if let pause = Self.shortest(began.duration(to: .now)) {
                moveDone = moveTotal
                try? await Task.sleep(for: pause)
            }
            cleanup = nil
            cleaning = false
            stopping = false
            // The inventory no longer matches the disk. The chosen folders stay for the next analysis.
            reset()
            report = result
            await monitor.refreshVolume()
            await countBin()
        }
    }

    /// Asks each app to quit, as ⌘Q does, and waits a little. One that stays open keeps its files.
    private func quit(_ apps: [pid_t]) async {
        let running = apps.compactMap(NSRunningApplication.init(processIdentifier:))
        for app in running {
            moveName = "Waiting for \(app.localizedName ?? "an app") to quit"
            _ = app.terminate()
        }
        for _ in 0..<60 where running.contains(where: { !$0.isTerminated }) && !stopping {
            try? await Task.sleep(for: .milliseconds(200))
        }
        moveName = ""
    }

    /// The whole Trash, for good. Only after the person confirms.
    func emptyBin(monitor: Monitor) {
        guard !emptying && !restoring && !cleaning else { return }
        guard !isolated else {
            emptyProblem = "The Trash is never emptied in a test."
            return
        }
        emptying = true
        emptyProblem = nil
        Task {
            let problem = await Finder.empty()
            emptying = false
            emptyProblem = problem?.text
            emptied = problem == nil
            await monitor.refreshVolume()
            await countBin()
        }
    }
    func countBin() async { if !isolated { bin = await Finder.count() } }

    /// What is left of the shortest time the progress stays on screen.
    private static func shortest(_ spent: Duration) -> Duration? {
        let least = Duration.milliseconds(1400)
        return spent < least ? least - spent : nil
    }

    func stopCleaning() {
        stopping = true
        cleanup?.cancel()
    }

    /// Returns items from the Trash to their original folders and updates the report in place.
    func restore(_ ids: Set<Int64>, monitor: Monitor) {
        guard !restoring && !busy && !cleaning && !emptying && !emptied else { return }
        let targets = report.filter { ids.contains($0.id) && $0.canRestore }
        guard !targets.isEmpty else { return }
        restoring = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Dictionary(uniqueKeysWithValues: targets.map { ($0.id, TrashService.restore($0)) })
            }.value
            report = report.map { result[$0.id] ?? $0 }
            restoring = false
            await monitor.refreshVolume()
        }
    }
}
