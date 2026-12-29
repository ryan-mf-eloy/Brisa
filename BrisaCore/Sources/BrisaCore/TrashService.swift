import FileProbe
import Foundation

public struct Outcome: Sendable, Identifiable {
    public let item: Entry
    public let failure: String?
    public var id: Int64 { item.id }
}

public struct Review: Sendable, Identifiable {
    public let id = UUID()
    public let items: [Entry]
    public let criteria: Criteria
    public let scope: Scope
    public var hasApps: Bool { items.contains { $0.kind == .application } }
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    public init?(items: [Entry], criteria: Criteria, scope: Scope, scan: ProgressInfo) {
        guard scan.finished != nil, !scan.cancelled, !items.isEmpty,
            items.allSatisfy({ $0.canSelect && scope.includes($0.path) && !$0.reasons(criteria).isEmpty })
        else { return nil }
        var seen = Set<Int64>()
        self.items = items.filter { seen.insert($0.id).inserted }
        self.scope = scope
        self.criteria = criteria
    }
}

public struct TrashService: Sendable {
    let allowed: ItemCheck
    let move: @Sendable (URL) throws -> Void

    public init(allowed: @escaping ItemCheck, move: @escaping @Sendable (URL) throws -> Void) {
        self.allowed = allowed
        self.move = move
    }

    public func perform(_ review: Review, confirmed: Bool, appsConfirmed: Bool) -> [Outcome] {
        guard confirmed && (!review.hasApps || appsConfirmed) else { return [] }
        return review.items.map { item in
            let failure = validateAndMove(item, in: review.scope)
            return Outcome(item: item, failure: failure)
        }
    }

    private func validateAndMove(_ item: Entry, in scope: Scope) -> String? {
        let parent = br_root((item.path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return "Pasta indisponível ou caminho alterado." }
        defer { close(parent) }
        let name = item.name
        func matches() -> Bool {
            var meta = BrisaStat()
            guard br_info(parent, name, &meta) == 0,
                (item.kind == .file ? meta.regular : meta.directory) != 0,
                meta.device == item.device, meta.inode == item.inode, meta.owner == item.owner,
                meta.modified == item.modified, meta.changed == item.changed,
                meta.bytes == item.logical, meta.links == item.links
            else { return false }
            return CleanupPolicy.risk(
                item.path, meta, kind: item.kind, empty: item.empty,
                cache: item.cache, scope: scope, writable: br_writable(parent, name) != 0) == item.risk
        }
        guard item.canSelect, matches(), allowed(item.path, item.kind) else {
            return "O item mudou, está em uso ou não tem permissão de remoção."
        }
        if item.kind == .directory {
            let child = br_child(parent, name)
            guard child >= 0 else { return "A pasta não está acessível." }
            defer { close(child) }
            guard let stream = br_stream(child) else { return "Não foi possível confirmar a pasta vazia." }
            defer { closedir(stream) }
            var code: Int32 = 0
            guard br_next(stream, &code) == nil && code == 0 else {
                return "A pasta deixou de estar vazia ou está inacessível."
            }
        }
        let url = URL(fileURLWithPath: item.path, isDirectory: item.kind != .file)
        // Reopen from the original path immediately before handing the URL to the system.
        let current = br_root((item.path as NSString).deletingLastPathComponent)
        guard current >= 0 else { return "Caminho alterado." }
        defer { close(current) }
        var original = BrisaStat()
        var now = BrisaStat()
        guard br_info(parent, nil, &original) == 0, br_info(current, nil, &now) == 0,
            original.device == now.device, original.inode == now.inode, matches()
        else { return "Identidade alterada." }
        do {
            try move(url)
            return nil
        } catch { return "Falha ao mover para a Lixeira. " + error.localizedDescription }
    }
}
