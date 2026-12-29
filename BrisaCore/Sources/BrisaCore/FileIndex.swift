import CSQLite
import Foundation

public enum InventoryError: LocalizedError {
    case database, unavailable
    public var errorDescription: String? {
        switch self {
        case .database: "Could not update the temporary index. Check the free disk space."
        case .unavailable: "Could not open this location."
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
                owner INTEGER, links INTEGER, project INTEGER, origin TEXT, name TEXT, folded TEXT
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
        case null
    }

    func execute(_ sql: String, _ args: [Value], row: (OpaquePointer) -> Void = { _ in }) throws {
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
                case .null: sqlite3_bind_null(handle, position)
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
        let ascii = e.path.utf8.allSatisfy { $0 < 0x80 }
        try execute(
            "INSERT INTO files VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            [
                .int(e.id), .int(e.parent), .text(e.path), .int(Int64(e.kind.rawValue)), .int(e.bytes),
                .int(e.logical), .int(Int64(e.risk.rawValue)), .int(e.cache ? 1 : 0), .int(e.empty ? 1 : 0),
                .int(e.installer ? 1 : 0), .int(e.incomplete ? 1 : 0), .int(e.device), .int(e.inode),
                .int(e.modified), .int(e.changed), .int(e.owner), .int(e.links), .int(e.project ? 1 : 0),
                .text(e.origin), .text(fold(e.name)), ascii ? .null : .text(fold(e.path)),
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
                    installer: n(9) != 0, incomplete: n(10) != 0, project: n(17) != 0,
                    origin: String(cString: sqlite3_column_text(stmt, 18)), device: n(11), inode: n(12),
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

/// Totals for one category or cache folder, with the part that can be marked for removal.
public struct Tally: Sendable, Equatable {
    public var count = 0
    public var bytes: Int64 = 0
    public var eligible = 0
    public var eligibleBytes: Int64 = 0
    public init() {}
}

public struct CacheGroup: Sendable, Identifiable, Equatable {
    public let origin: String
    public let tally: Tally
    public var id: String { origin }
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
        let text = fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        if !text.isEmpty {
            // Siblings share the parent path. Matching it would return the whole level.
            condition += " AND instr(name,?)>0"
            args.append(.text(text))
        }
        return try page(condition, args, order: .size, offset: offset, limit: limit)
    }

    private static let selectable = "(risk<>0 AND incomplete=0)"
    /// The same decision as `Entry.tier`, for whole lists.
    private static let tier =
        "(CASE WHEN NOT \(selectable) THEN \(Tier.protected.rawValue) WHEN cache=1 THEN \(Tier.recommended.rawValue) "
        + "WHEN installer=1 OR empty=1 THEN \(Tier.check.rawValue) ELSE \(Tier.high.rawValue) END)"

    private func rules(_ criteria: Criteria) -> [(Category, String, [Database.Value])] {
        [
            (.cache, "cache=1", []), (.empty, "empty=1", []), (.installer, "installer=1", []),
            (.old, "(kind=0 AND modified>0 AND modified<=?)", [.int(criteria.cutoff)]),
            (.large, "(kind=0 AND bytes>=?)", [.int(criteria.bytes)]), (.apps, "kind=2", []),
        ]
    }

    /// Every filter except the category.
    private func filters(_ query: Query) -> (String, [Database.Value]) {
        var condition = "parent<>0"
        var args = [Database.Value]()
        if query.eligibleOnly { condition += " AND " + Self.selectable }
        if let risk = query.risk {
            condition += " AND risk=?"
            args.append(.int(Int64(risk.rawValue)))
        }
        if let tier = query.tier {
            condition += " AND " + Self.tier + "=?"
            args.append(.int(Int64(tier.rawValue)))
        }
        let text = fold(query.text.trimmingCharacters(in: .whitespacesAndNewlines))
        if !text.isEmpty {
            condition += " AND instr(coalesce(folded,lower(path)),?)>0"
            args.append(.text(text))
        }
        if !query.location.isEmpty && query.location != "/" {
            condition += " AND (path=? OR instr(path,?)=1)"
            args += [.text(query.location), .text(query.location + "/")]
        }
        if !query.origin.isEmpty {
            condition += " AND origin=?"
            args.append(.text(query.origin))
        }
        return (condition, args)
    }

    private func condition(_ query: Query) -> (String, [Database.Value]) {
        let active = rules(query.criteria).filter { query.category == .all || $0.0 == query.category }
        let base = filters(query)
        return (
            "WHERE " + base.0 + " AND (" + active.map(\.1).joined(separator: " OR ") + ")",
            base.1 + active.flatMap(\.2)
        )
    }

    public func candidates(_ query: Query, offset: Int = 0, limit: Int = 100) throws -> Page {
        let (clause, args) = condition(query)
        return try page(clause, args, order: query.order, offset: offset, limit: limit)
    }

    /// Everything that may be marked under the current filters, up to `limit` items.
    public func eligible(_ query: Query, limit: Int) throws -> [Entry] {
        var query = query
        query.eligibleOnly = true
        let (clause, args) = condition(query)
        return try db.rows(clause + " ORDER BY bytes DESC, id LIMIT ?", args + [.int(Int64(limit))])
    }

    /// Size of each category under the other active filters, in a single pass over the index.
    public func summary(_ query: Query) throws -> [Category: Tally] {
        let list = rules(query.criteria)
        let all = list.map(\.1).joined(separator: " OR ")
        let columns = [(Category.all, all, list.flatMap(\.2))] + list
        var fields = [String]()
        var args = [Database.Value]()
        for (_, rule, values) in columns {
            for amount in ["1", "bytes"] {
                fields.append("coalesce(sum(CASE WHEN (\(rule)) THEN \(amount) END),0)")
                fields.append("coalesce(sum(CASE WHEN (\(rule)) AND \(Self.selectable) THEN \(amount) END),0)")
                args += values + values
            }
        }
        let base = filters(query)
        var result = [Category: Tally]()
        try db.execute(
            "SELECT " + fields.joined(separator: ",") + " FROM files WHERE " + base.0, args + base.1
        ) { row in
            for (index, column) in columns.enumerated() {
                var tally = Tally()
                let first = Int32(index * 4)
                tally.count = Int(sqlite3_column_int64(row, first))
                tally.eligible = Int(sqlite3_column_int64(row, first + 1))
                tally.bytes = sqlite3_column_int64(row, first + 2)
                tally.eligibleBytes = sqlite3_column_int64(row, first + 3)
                result[column.0] = tally
            }
        }
        return result
    }

    /// Size of each category inside each group of advice, in a single pass over the index.
    public func tiers(_ query: Query) throws -> [Tier: [Category: Tally]] {
        let list = rules(query.criteria)
        let columns = [(Category.all, list.map(\.1).joined(separator: " OR "), list.flatMap(\.2))] + list
        var fields = [Self.tier]
        var args = [Database.Value]()
        for (_, rule, values) in columns {
            for amount in ["1", "bytes"] {
                fields.append("coalesce(sum(CASE WHEN (\(rule)) THEN \(amount) END),0)")
                args += values
            }
        }
        var query = query
        query.tier = nil
        let base = filters(query)
        var result = [Tier: [Category: Tally]]()
        try db.execute(
            "SELECT " + fields.joined(separator: ",") + " FROM files WHERE " + base.0 + " GROUP BY 1", args + base.1
        ) { row in
            guard let tier = Tier(rawValue: Int(sqlite3_column_int64(row, 0))) else { return }
            for (index, column) in columns.enumerated() {
                var tally = Tally()
                tally.count = Int(sqlite3_column_int64(row, Int32(index * 2 + 1)))
                tally.bytes = sqlite3_column_int64(row, Int32(index * 2 + 2))
                if tier != .protected { (tally.eligible, tally.eligibleBytes) = (tally.count, tally.bytes) }
                result[tier, default: [:]][column.0] = tally
            }
        }
        return result
    }

    /// Cache files gathered by the folder of the app that owns them, largest first.
    public func cacheGroups(_ query: Query) throws -> [CacheGroup] {
        var query = query
        query.category = .cache
        query.origin = ""
        let (clause, args) = condition(query)
        let ok = Self.selectable
        var result = [CacheGroup]()
        try db.execute(
            "SELECT origin, count(*), sum(bytes), sum(\(ok)), sum(CASE WHEN \(ok) THEN bytes ELSE 0 END) FROM files "
                + clause + " AND origin<>'' GROUP BY origin ORDER BY 3 DESC, 1", args
        ) { row in
            var tally = Tally()
            tally.count = Int(sqlite3_column_int64(row, 1))
            tally.bytes = sqlite3_column_int64(row, 2)
            tally.eligible = Int(sqlite3_column_int64(row, 3))
            tally.eligibleBytes = sqlite3_column_int64(row, 4)
            result.append(CacheGroup(origin: String(cString: sqlite3_column_text(row, 0)), tally: tally))
        }
        return result
    }

    private func page(_ condition: String, _ args: [Database.Value], order: Query.Order, offset: Int, limit: Int)
        throws -> Page
    {
        let sort =
            switch order {
            case .size: "bytes DESC"
            case .name: "name, path"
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
