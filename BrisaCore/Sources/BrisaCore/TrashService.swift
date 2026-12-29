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

    private init(_ items: [Entry], from review: Review) {
        self.items = items
        criteria = review.criteria
        scope = review.scope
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
            if stop() { return Outcome(item, .stopped, failure: "Não processado. Você interrompeu o envio.") }
            progress(index, item)
            return validateAndMove(item, in: review.scope)
        }
    }

    private func validateAndMove(_ item: Entry, in scope: Scope) -> Outcome {
        func refuse(_ reason: String) -> Outcome { Outcome(item, .refused, failure: reason) }
        let parent = br_root((item.path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return refuse("A pasta não está disponível ou o caminho mudou.") }
        defer { close(parent) }
        let name = item.name
        func problem() -> String? {
            var meta = BrisaStat()
            let status = br_info(parent, name, &meta)
            guard status == 0 else {
                return status == ENOENT ? "O item não existe mais neste local." : explain(status) + "."
            }
            guard (item.kind == .file ? meta.regular : meta.directory) != 0,
                meta.device == item.device, meta.inode == item.inode
            else { return "Outro item ocupou este caminho depois da análise." }
            guard meta.owner == item.owner, meta.modified == item.modified, meta.changed == item.changed,
                meta.bytes == item.logical, meta.links == item.links
            else { return "O item foi alterado depois da análise. Analise novamente para revisá-lo." }
            let risk = CleanupPolicy.risk(
                item.path, meta, kind: item.kind, empty: item.empty,
                cache: item.cache, scope: scope, writable: br_writable(parent, name) != 0, project: item.project)
            return risk == item.risk ? nil : "O item está protegido ou sem permissão de remoção."
        }
        guard item.canSelect else { return refuse("O item está protegido.") }
        if let reason = problem() { return refuse(reason) }
        guard allowed(item.path, item.kind) else {
            return refuse(
                item.kind == .application
                    ? "O aplicativo está aberto ou não pode ser identificado com segurança. Feche-o e tente de novo."
                    : "O item está em uso por um aplicativo aberto ou é sincronizado com a nuvem.")
        }
        if item.kind == .directory {
            let child = br_child(parent, name)
            guard child >= 0 else { return refuse("A pasta não está acessível.") }
            defer { close(child) }
            guard let stream = br_stream(child) else {
                return refuse("Não foi possível confirmar que a pasta está vazia.")
            }
            defer { closedir(stream) }
            var code: Int32 = 0
            guard br_next(stream, &code) == nil && code == 0 else {
                return refuse("A pasta deixou de estar vazia ou está inacessível.")
            }
        }
        let url = URL(fileURLWithPath: item.path, isDirectory: item.kind != .file)
        // Reopen from the original path immediately before handing the URL to the system.
        let current = br_root((item.path as NSString).deletingLastPathComponent)
        guard current >= 0 else { return refuse("O caminho mudou.") }
        defer { close(current) }
        var original = BrisaStat()
        var now = BrisaStat()
        guard br_info(parent, nil, &original) == 0, br_info(current, nil, &now) == 0,
            original.device == now.device, original.inode == now.inode, problem() == nil
        else { return refuse("O caminho mudou durante a verificação.") }
        do {
            return Outcome(item, .moved, trashed: try move(url))
        } catch {
            let denied = [.fileWriteNoPermission, .fileReadNoPermission].contains((error as? CocoaError)?.code)
            return Outcome(item, .refused, failure: Self.message(for: error, kind: item.kind), denied: denied)
        }
    }

    static func message(for error: Error, kind: Kind) -> String {
        let base = "Nada foi apagado. "
        switch (error as? CocoaError)?.code {
        case .fileWriteNoPermission, .fileReadNoPermission:
            return base + "O macOS não permitiu mover este item. Em Privacidade e Segurança, confira "
                + (kind == .application ? "Gerenciamento de Apps." : "Arquivos e Pastas.")
        case .fileNoSuchFile, .fileReadNoSuchFile: return base + "O item não existe mais neste local."
        case .fileWriteOutOfSpace: return base + "Não há espaço livre para concluir a operação."
        case .fileWriteVolumeReadOnly: return base + "O volume aceita somente leitura."
        case .featureUnsupported: return base + "Este volume não oferece Lixeira."
        default: return base + "O sistema recusou o envio à Lixeira. " + error.localizedDescription
        }
    }

    /// Puts an item back where it was. Refuses to replace anything and only touches the same file it moved.
    public static func restore(_ outcome: Outcome) -> Outcome {
        guard outcome.canRestore, let trashed = outcome.trashed else { return outcome }
        let item = outcome.item
        func keep(_ reason: String) -> Outcome {
            Outcome(item, .moved, failure: reason + " O item continua na Lixeira.", trashed: trashed)
        }
        let bin = br_root(trashed.deletingLastPathComponent().path)
        defer { if bin >= 0 { close(bin) } }
        // Without Full Disk Access macOS may refuse to list the Trash and still allow moving our own item out.
        let source = bin >= 0 ? bin : AT_FDCWD
        let name = bin >= 0 ? trashed.lastPathComponent : trashed.path
        var meta = BrisaStat()
        switch br_info(source, name, &meta) {
        case 0: break
        case ENOENT: return Outcome(item, .moved, failure: "O item não está mais na Lixeira.", trashed: nil)
        case EACCES, EPERM: return keep("O macOS não permitiu ler a Lixeira. Abra-a e use Colocar de Volta.")
        case let code: return keep(explain(code) + ".")
        }
        guard meta.device == item.device, meta.inode == item.inode else {
            return keep("O arquivo na Lixeira não é o mesmo que foi enviado.")
        }
        let parent = br_root((item.path as NSString).deletingLastPathComponent)
        guard parent >= 0 else { return keep("A pasta original não está disponível.") }
        defer { close(parent) }
        switch br_rename(source, name, parent, item.name) {
        case 0: return Outcome(item, .restored)
        case EEXIST: return keep("Já existe outro item no local original.")
        case EACCES, EPERM: return keep("O macOS não permitiu mover o item. Abra a Lixeira e use Colocar de Volta.")
        case let code: return keep(explain(code) + ".")
        }
    }
}
