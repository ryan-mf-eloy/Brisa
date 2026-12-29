import FileProbe
import Foundation

public enum Kind: Int, Sendable, CaseIterable {
    case file, directory, application, package
    public var label: String {
        switch self {
        case .file: "Arquivo"
        case .directory: "Pasta"
        case .application: "Aplicativo"
        case .package: "Pacote"
        }
    }
}

public enum Category: String, CaseIterable, Sendable, Identifiable {
    case all = "Todos"
    case cache = "Cache em disco"
    case empty = "Vazios"
    case old = "Antigos"
    case large = "Grandes"
    case installer = "Instaladores"
    case apps = "Aplicativos"
    public var id: Self { self }
    /// Marking every page at once is offered only where the content is regenerable, empty or an installer.
    /// Personal files and applications are always chosen page by page.
    public var allowsBulkSelection: Bool { [.cache, .empty, .installer].contains(self) }
}

public enum Risk: Int, Sendable, CaseIterable {
    case protected, moderate, high
    public var label: String {
        switch self {
        case .protected: "Protegido"
        case .moderate: "Atenção"
        case .high: "Risco alto"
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
            if incomplete { return "Leitura incompleta. Não é possível confirmar o conteúdo deste item." }
            if links > 1 && kind == .file {
                return "Arquivo com vários vínculos físicos. O espaço é contabilizado apenas uma vez."
            }
            if kind == .application {
                return "App aberto, protegido, não gravável ou sem identificação segura. Confira no Finder."
            }
            if project {
                return "Faz parte de um projeto com controle de versão. O Brisa não remove itens de projetos."
            }
            let ext = (path as NSString).pathExtension.lowercased()
            if CleanupPolicy.sensitive.contains(ext) {
                return "Pode guardar chaves ou credenciais. O Brisa não remove este tipo de arquivo."
            }
            if CleanupPolicy.partial.contains(ext) {
                return "Pode ser um download em andamento. Conclua ou cancele no aplicativo de origem."
            }
            if cache { return "Cache protegido, em uso ou sem origem reconhecida. Confira no Finder." }
            return "Somente leitura. O local, o tipo, as permissões ou a sincronização com a nuvem impedem a remoção."
        }
        if kind == .application {
            return "O app deixará de estar instalado. Os dados associados serão preservados."
        }
        if cache { return "O aplicativo pode recriar dados e precisar de novos downloads." }
        if empty { return "Mesmo vazio, o item pode ter uma função. Confira sua origem." }
        return "Pode conter dados pessoais. Tamanho e data não indicam que você deixou de precisar do item."
    }
}

public struct Query: Sendable, Equatable {
    public enum Order: String, CaseIterable, Sendable {
        case size = "Tamanho"
        case name = "Nome"
        case newest = "Recentes"
        case oldest = "Antigos"
    }
    public var criteria = Criteria()
    public var category = Category.all
    public var risk: Risk?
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
    case EACCES, EPERM: "Acesso negado pelo macOS"
    case ENOENT: "Local inexistente"
    case ELOOP, ENOTDIR: "O caminho passa por um link, que o Brisa não segue"
    case EMFILE, ENFILE: "Limite de pastas abertas atingido"
    case ENAMETOOLONG: "Caminho longo demais"
    case EIO: "Falha de leitura no disco"
    default: "Erro \(code) do sistema"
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
