import CSQLite
import Foundation

public enum InventoryError: LocalizedError {
    case database, unavailable
    public var errorDescription: String? {
        switch self {
        case .database: "Não foi possível atualizar o índice temporário. Verifique o espaço em disco."
        case .unavailable: "Não foi possível iniciar o acesso a este local."
        }
    }
}

// A private temporary SQLite database is automatically discarded when closed.
// Only FileIndex's actor accesses this connection.
final class Database {
    private var connection: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init() throws {
        guard sqlite3_open("", &connection) == SQLITE_OK else { throw InventoryError.database }
        try run(
            """
            PRAGMA cache_size=-8192;
            PRAGMA journal_mode=OFF;
            CREATE TABLE files (
                id INTEGER PRIMARY KEY, parent INTEGER, path TEXT, kind INTEGER, bytes INTEGER,
                logical INTEGER, risk INTEGER, cache INTEGER, empty INTEGER, installer INTEGER,
                incomplete INTEGER, device INTEGER, inode INTEGER, modified INTEGER, changed INTEGER,
                owner INTEGER, links INTEGER
            );
            CREATE INDEX hierarchy ON files(parent, bytes DESC);
            CREATE TABLE seen(device INTEGER, inode INTEGER, PRIMARY KEY(device,inode)) WITHOUT ROWID;
            """)
    }
    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close(connection)
    }

    func run(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw InventoryError.database }
    }

    enum Value {
        case int(Int64)
        case text(String)
    }

    private func execute(_ sql: String, _ args: [Value], row: (OpaquePointer) -> Void = { _ in }) throws {
        var handle = statements[sql]
        if handle == nil {
            guard sqlite3_prepare_v2(connection, sql, -1, &handle, nil) == SQLITE_OK else {
                throw InventoryError.database
            }
            statements[sql] = handle
        }
        guard let handle else { throw InventoryError.database }
        defer {
            sqlite3_reset(handle)
            sqlite3_clear_bindings(handle)
        }
        for (i, arg) in args.enumerated() {
            let position = Int32(i + 1)
            let status =
                switch arg {
                case .int(let value): sqlite3_bind_int64(handle, position, value)
                case .text(let value):
                    sqlite3_bind_text(
                        handle, position, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }
            guard status == SQLITE_OK else { throw InventoryError.database }
        }
        while true {
            switch sqlite3_step(handle) {
            case SQLITE_ROW: row(handle)
            case SQLITE_DONE: return
            default: throw InventoryError.database
            }
        }
    }

    func firstVisit(device: Int64, inode: Int64) throws -> Bool {
        try execute("INSERT OR IGNORE INTO seen VALUES (?,?)", [.int(device), .int(inode)])
        return sqlite3_changes(connection) > 0
    }

    func insert(_ e: Entry) throws {
        try execute(
            "INSERT INTO files VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            [
                .int(e.id), .int(e.parent), .text(e.path), .int(Int64(e.kind.rawValue)), .int(e.bytes),
                .int(e.logical), .int(Int64(e.risk.rawValue)), .int(e.cache ? 1 : 0), .int(e.empty ? 1 : 0),
                .int(e.installer ? 1 : 0), .int(e.incomplete ? 1 : 0), .int(e.device), .int(e.inode),
                .int(e.modified), .int(e.changed), .int(e.owner), .int(e.links),
            ])
    }

    func rows(_ clause: String, _ args: [Value]) throws -> [Entry] {
        var result = [Entry]()
        try execute("SELECT * FROM files " + clause, args) { stmt in
            func n(_ column: Int32) -> Int64 { sqlite3_column_int64(stmt, column) }
            result.append(
                Entry(
                    id: n(0), parent: n(1), path: String(cString: sqlite3_column_text(stmt, 2)),
                    kind: Kind(rawValue: Int(n(3))) ?? .package, bytes: n(4), logical: n(5),
                    risk: Risk(rawValue: Int(n(6))) ?? .protected, cache: n(7) != 0, empty: n(8) != 0,
                    installer: n(9) != 0, incomplete: n(10) != 0, device: n(11), inode: n(12),
                    modified: n(13), changed: n(14), owner: n(15), links: n(16)))
        }
        return result
    }

    func totals(_ clause: String, _ args: [Value]) throws -> (Int, Int64) {
        var total = (0, Int64(0))
        try execute("SELECT count(*), coalesce(sum(bytes),0) FROM files " + clause, args) {
            total = (Int(sqlite3_column_int64($0, 0)), sqlite3_column_int64($0, 1))
        }
        return total
    }
}

public struct Page: Sendable {
    public var items: [Entry] = []
    public var count = 0
    public var bytes: Int64 = 0
    public init() {}
}

public struct Arc: Sendable {
    public let entry: Entry?
    public let start, end: Double
    public let level, color: Int
    public let bytes: Int64
}

public actor FileIndex {
    let db: Database
    var attempted = false
    public init() throws { db = try Database() }

    public func children(_ parent: Int64, search: String = "", offset: Int = 0, limit: Int = 100) throws -> Page {
        var condition = "WHERE parent=?"
        var args: [Database.Value] = [.int(parent)]
        if !search.isEmpty {
            condition += " AND instr(lower(path),lower(?))>0"
            args.append(.text(search))
        }
        return try page(condition, args, order: .size, offset: offset, limit: limit)
    }

    public func candidates(_ query: Query, offset: Int = 0, limit: Int = 100) throws -> Page {
        let fields: [(Category, String, [Database.Value])] = [
            (.cache, "cache=1", []), (.empty, "empty=1", []), (.installer, "installer=1", []),
            (.old, "(kind=0 AND modified>0 AND modified<=?)", [.int(query.criteria.cutoff)]),
            (.large, "(kind=0 AND bytes>=?)", [.int(query.criteria.bytes)]), (.apps, "kind=2", []),
        ]
        let rules = fields.filter { query.category == .all || $0.0 == query.category }
        var condition = "WHERE parent<>0 AND (" + rules.map(\.1).joined(separator: " OR ") + ")"
        var args = rules.flatMap(\.2)
        if query.eligibleOnly { condition += " AND risk<>0 AND incomplete=0" }
        if let risk = query.risk {
            condition += " AND risk=?"
            args.append(.int(Int64(risk.rawValue)))
        }
        if !query.text.isEmpty {
            condition += " AND instr(lower(path),lower(?))>0"
            args.append(.text(query.text))
        }
        if !query.location.isEmpty && query.location != "/" {
            condition += " AND (path=? OR instr(path,?)=1)"
            args += [.text(query.location), .text(query.location + "/")]
        }
        return try page(condition, args, order: query.order, offset: offset, limit: limit)
    }

    private func page(_ condition: String, _ args: [Database.Value], order: Query.Order, offset: Int, limit: Int)
        throws -> Page
    {
        let sort =
            switch order {
            case .size: "bytes DESC"
            case .name: "path COLLATE NOCASE"
            case .oldest: "modified ASC"
            case .newest: "modified DESC"
            }
        var result = Page()
        (result.count, result.bytes) = try db.totals(condition, args)
        result.items = try db.rows(
            condition + " ORDER BY " + sort + ", id LIMIT ? OFFSET ?",
            args + [.int(Int64(limit)), .int(Int64(offset))])
        return result
    }

    public func cacheBreakdown(root: String) throws -> [Int64] {
        let total = try db.totals("WHERE cache=1", []).1
        let apple = try db.totals("WHERE cache=1 AND instr(path,?)=1", [.text(root + "/com.apple.")]).1
        let protected = try db.totals("WHERE cache=1 AND risk=0", []).1
        return [total - protected, apple, max(0, protected - apple)]
    }

    // Bound the number of sectors. Tiny siblings share one segment, never disappear from the table.
    public func arcs(parent: Int64, total: Int64) throws -> [Arc] {
        guard total > 0 else { return [] }
        var output = [Arc]()
        func visit(
            _ id: Int64, _ bytes: Int64, _ start: Double, _ stop: Double,
            _ level: Int, _ color: Int
        ) throws {
            guard level < 4, bytes > 0, stop - start >= 0.004 else { return }
            let items = try db.rows("WHERE parent=? ORDER BY bytes DESC, id LIMIT 48", [.int(id)])
            var cursor = start
            var remaining = bytes
            for (index, entry) in items.enumerated() {
                let span = (stop - start) * Double(entry.bytes) / Double(bytes)
                if span < 0.002 { break }
                let next = min(stop, cursor + span)
                let hue = level == 0 ? index : color
                output.append(
                    Arc(entry: entry, start: cursor, end: next, level: level, color: hue, bytes: entry.bytes))
                if entry.kind == .directory { try visit(entry.id, entry.bytes, cursor, next, level + 1, hue) }
                cursor = next
                remaining -= entry.bytes
            }
            if remaining > 0 {
                output.append(Arc(entry: nil, start: cursor, end: stop, level: level, color: -1, bytes: remaining))
            }
        }
        try visit(parent, total, 0, 1, 0, 0)
        return output
    }

    public func trail(to entry: Entry) throws -> [Entry] {
        var chain = [entry]
        var id = entry.parent
        while id > 0, let next = try db.rows("WHERE id=?", [.int(id)]).first {
            chain.append(next)
            id = next.parent
        }
        return chain.reversed()
    }
}
