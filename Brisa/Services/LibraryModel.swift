import AppKit
import BrisaCore
import Observation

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
        return true
    }
}

@MainActor @Observable
final class LibraryModel {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var defaults: [String] {
        [home + "/Library/Caches", home + "/Downloads", "/Applications", home + "/Applications"]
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
    var cleaning = false
    var errorText: String?
    var cache: [Int64]?
    var trail = [Entry]()
    var query = Query() {
        didSet {
            if query.criteria != oldValue.criteria {
                selected = selected.filter { !$0.value.reasons(query.criteria).isEmpty }
            }
        }
    }
    var selected = [Int64: Entry]()
    var report = [Outcome]()
    var scanID = UUID()
    private var task: Task<Void, Never>?

    init() { chosen = Set(defaults.prefix(3)) }
    var hasResults: Bool { db != nil && !busy && status.finished != nil && status.readableRoots > 0 }
    var canReview: Bool { hasResults && !cleaning && !status.cancelled }
    var selectedBytes: Int64 { selected.values.reduce(0) { $0 + $1.bytes } }
    var cacheTotal: Int64? { cache?.reduce(0, +) }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.prompt = "Incluir na análise"
        panel.message = "Escolha pastas locais. O Brisa só consultará o inventário ao iniciar a análise."
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.path
                guard path != "/", !path.hasPrefix("/Volumes/"), !path.hasPrefix("/System/Volumes/"),
                    (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
                else {
                    errorText =
                        "Escolha uma pasta local no disco de inicialização. Para examinar o disco, use a análise profunda."
                    continue
                }
                if !defaults.contains(path) && !extra.contains(path) { extra.append(path) }
                chosen.insert(path)
            }
        }
    }

    func reset() {
        guard !busy && !cleaning else { return }
        db = nil
        status = ProgressInfo()
        cache = nil
        trail = []
        selected = [:]
        query = Query()
        report = []
        scope = nil
        scanID = UUID()
        errorText = nil
    }

    func scan() {
        guard !busy && !cleaning else { return }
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
                    Task { @MainActor in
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
                if result.cacheRead && !status.cancelled {
                    cache = try await index.cacheBreakdown(root: roots.caches)
                }
                if cancelling {
                    status.cancelled = true
                    cache = nil
                }
                if result.readableRoots == 0 && !result.cancelled {
                    errorText = "Não foi possível ler os locais marcados. Confira os acessos abaixo."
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

    func select(_ item: Entry, _ value: Bool) {
        guard canReview && item.canSelect && !item.reasons(query.criteria).isEmpty else { return }
        selected[item.id] = value ? item : nil
    }

    func review() -> Review? {
        guard let scope, canReview else { return nil }
        return Review(
            items: selected.values.sorted { $0.path < $1.path }, criteria: query.criteria, scope: scope,
            scan: status)
    }

    func clean(_ review: Review, appsConfirmed: Bool, monitor: Monitor) {
        guard canReview, !review.hasApps || appsConfirmed, review.items.count == selected.count,
            review.items.allSatisfy({ selected[$0.id] == $0 })
        else { return }
        cleaning = true
        let caches = review.scope.caches
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                let service = TrashService(
                    allowed: { path, kind in
                        if kind != .application && !path.hasPrefix(caches + "/") { return true }
                        let current = DispatchQueue.main.sync { AppPolicy(caches: caches) }
                        return current.permits(path, kind)
                    },
                    move: { url in
                        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    })
                return service.perform(review, confirmed: true, appsConfirmed: appsConfirmed)
            }.value
            cleaning = false
            reset()
            report = result
            await monitor.update()
        }
    }
}
