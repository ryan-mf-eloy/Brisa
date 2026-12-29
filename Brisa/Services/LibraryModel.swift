import AppKit
import BrisaCore
import Observation
import os

// Values captured on the main actor. No NSWorkspace objects cross into the scanner.
struct AppPolicy: Sendable {
    let active: Set<String>
    let paths: Set<String>
    let caches: String
    @MainActor init(caches: String) {
        let running = NSWorkspace.shared.runningApplications
        active = Set(running.compactMap { $0.bundleIdentifier?.lowercased() })
        paths = Set(running.compactMap { $0.bundleURL?.path })
        self.caches = caches
    }

    func permits(_ path: String, _ kind: Kind) -> Bool {
        if kind == .application {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard !paths.contains(path), path != Bundle.main.bundleURL.path,
                !paths.contains(where: { $0.hasPrefix(path + "/") })
            else { return false }
            for component in ["Contents", "Contents/Info.plist"] {
                guard
                    (try? url.appendingPathComponent(component).resourceValues(forKeys: [.isSymbolicLinkKey])
                        .isSymbolicLink) == false
                else {
                    return false
                }
            }
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier?.lowercased(),
                !id.hasPrefix("com.apple."), id != Bundle.main.bundleIdentifier?.lowercased(),
                bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
                !active.contains(id)
            else { return false }
        }
        if path.hasPrefix(caches + "/"), let folder = path.dropFirst(caches.count + 1).split(separator: "/").first
        {
            let key = folder.lowercased()
            return !active.contains(where: { key == $0 || key.hasPrefix($0 + ".") })
        }
        // Removing a synchronized file here would also remove it from the other devices.
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
        return values?.isUbiquitousItem != true
    }
}

/// Open apps are read again for each application and at most once per second for cache files, so that
/// thousands of small files do not keep the main thread busy.
private final class LivePolicy: Sendable {
    private let caches: String
    private let last = OSAllocatedUnfairLock<(policy: AppPolicy, time: ContinuousClock.Instant)?>(initialState: nil)
    init(caches: String) { self.caches = caches }

    func permits(_ path: String, _ kind: Kind) -> Bool {
        if kind != .application, let recent = last.withLock({ $0 }), recent.time.duration(to: .now) < .seconds(1) {
            return recent.policy.permits(path, kind)
        }
        let caches = caches
        let policy = DispatchQueue.main.sync { MainActor.assumeIsolated { AppPolicy(caches: caches) } }
        last.withLock { $0 = (policy, .now) }
        return policy.permits(path, kind)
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
            let kept = selected.filter { !$0.value.reasons(query.criteria).isEmpty }
            let dropped = selected.count - kept.count
            guard dropped > 0 else { return }
            selected = kept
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

    func reset() {
        guard !busy && !cleaning else { return }
        db = nil
        status = ProgressInfo()
        cache = nil
        overview = nil
        tiers = [:]
        owners = []
        trail = []
        unmarkAll()
        query = Query()
        notice = nil
        report = []
        scope = nil
        scanID = UUID()
        errorText = nil
    }

    func scan() {
        guard !busy && !cleaning && !restoring else { return }
        reset()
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
                let result = try await index.scan(roots, allowed: { path, kind in policy.permits(path, kind) }) {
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

    func select(_ item: Entry, _ value: Bool) { select([item], value) }

    func select(_ items: [Entry], _ value: Bool) {
        guard canReview else { return }
        notice = nil
        for item in items where item.canSelect && !item.reasons(query.criteria).isEmpty {
            guard (selected[item.id] != nil) != value else { continue }
            selected[item.id] = value ? item : nil
            selectedBytes += value ? item.bytes : -item.bytes
            selectedTiers[item.tier, default: 0] += value ? 1 : -1
            if !item.origin.isEmpty { markedOrigins[item.origin, default: 0] += value ? 1 : -1 }
        }
    }

    private static func origins(_ items: some Sequence<Entry>) -> [String: Int] {
        items.reduce(into: [:]) { if !$1.origin.isEmpty { $0[$1.origin, default: 0] += 1 } }
    }

    func unmarkAll() {
        selected = [:]
        selectedBytes = 0
        selectedTiers = [:]
        markedOrigins = [:]
        notice = nil
    }

    /// Marks every item allowed by the filter, on all pages. Only for categories without personal files.
    func markAll(_ filter: Query) async {
        guard filter.category.allowsBulkSelection, let index = db else { return }
        do {
            let items = try await index.eligible(filter, limit: Self.bulkLimit)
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
        guard let scope, canReview else { return nil }
        let review = Review(
            items: selected.values.sorted { $0.path < $1.path }, criteria: query.criteria, scope: scope,
            scan: status)
        if review == nil { notice = "This selection can no longer be confirmed. Select the items again." }
        return review
    }

    func clean(_ review: Review, appsConfirmed: Bool, monitor: Monitor) {
        guard canReview, !review.hasApps || appsConfirmed, !review.items.isEmpty,
            review.items.allSatisfy({ selected[$0.id] == $0 })
        else { return }
        cleaning = true
        stopping = false
        moveDone = 0
        moveTotal = review.items.count
        moveName = ""
        let policy = LivePolicy(caches: review.scope.caches)
        // Enough updates for a smooth bar without flooding the interface in large batches.
        let step = max(1, review.items.count / 500)
        let work = Task.detached(priority: .userInitiated) {
            let service = TrashService(
                allowed: { path, kind in policy.permits(path, kind) },
                move: { url in
                    var target: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &target)
                    return target as URL?
                })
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
        }
    }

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
        guard !restoring && !busy && !cleaning else { return }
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
