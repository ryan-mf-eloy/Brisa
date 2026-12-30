import CSQLite
import Foundation

/// The rest of what Apple keeps about malware on every Mac, besides the rules: an older list with patterns and hashes, the
/// makers and programs whose trust was taken away, and the extensions of browsers that macOS refuses.
public struct AppleList: Sendable {
    /// A maker, by the ten letters that Apple gives to each one.
    public private(set) var teams = Set<String>()
    /// The hash that names a signed program, as twenty bytes.
    public private(set) var programs = Set<Data>()
    public private(set) var extensions = Set<String>()
    /// The older list, written again as rules.
    public private(set) var rules = ""
    public private(set) var written = 0
    /// Entries that compare several files of one app at the same time. They are of the years before 2013.
    public private(set) var left = 0

    public init() {}

    /// - Parameters:
    ///   - list: `XProtect.plist`.
    ///   - meta: `XProtect.meta.plist`.
    ///   - database: path of `gk.db`.
    public init(list: Data?, meta: Data?, database: String?) {
        if let list { read(list) }
        if let meta, let object = (try? PropertyListSerialization.propertyList(from: meta, format: nil)) as? [String: Any],
            let refused = (object["ExtensionBlacklist"] as? [String: Any])?["Extensions"] as? [[String: Any]]
        {
            extensions = Set(refused.compactMap { $0["CFBundleIdentifier"] as? String }.map { $0.lowercased() })
        }
        if let database { read(database: database) }
    }

    // MARK: The older list

    private static let kinds: [String: String] = [
        "public.unix-executable": "(uint32(0) == 0xfeedface or uint32(0) == 0xfeedfacf or uint32be(0) == 0xfeedface or uint32be(0) == 0xcafebabe or uint16be(0) == 0x2321)",
        "com.apple.mach-o-dylib": "(uint32(0) == 0xfeedface or uint32(0) == 0xfeedfacf or uint32be(0) == 0xfeedface or uint32be(0) == 0xcafebabe)",
        "com.apple.applescript.script": "uint32be(0) == 0x46617364",
        "com.apple.installer-package-archive": "uint32be(0) == 0x78617221",
    ]

    private mutating func read(_ data: Data) {
        guard let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [[String: Any]] else { return }
        for (number, entry) in entries.enumerated() {
            guard let name = entry["Description"] as? String, let matches = entry["Matches"] as? [[String: Any]] else { continue }
            var words = [String]()
            var kind: String?
            var weight = 0
            // Everything about one kind of file is about one file. The rest compares several.
            let condition = Self.condition(matches, all: true, &words, &kind, &weight)
            guard let condition, let kind, let head = Self.kinds[kind], weight >= 24, name.allSatisfy({ $0 != "\"" && $0 != "\\" && !$0.isNewline })
            else {
                left += 1
                continue
            }
            let strings = words.isEmpty ? "" : " strings: " + words.joined(separator: " ")
            rules += "rule Apple_List_\(number) { meta: description = \"\(name)\"\(strings) condition: \(head) and \(condition) }\n"
            written += 1
        }
    }

    /// - Parameter weight: how many bytes have to be the same, at least. With few, an honest program could match.
    private static func condition(
        _ matches: [[String: Any]], all: Bool, _ words: inout [String], _ kind: inout String?, _ weight: inout Int
    ) -> String? {
        var parts = [String]()
        var least = Int.max
        for match in matches {
            var here = 0
            if let inner = match["Matches"] as? [[String: Any]] {
                guard let part = condition(inner, all: match["MatchType"] as? String != "MatchAny", &words, &kind, &here) else { return nil }
                parts.append(part)
            } else {
                let file = match["MatchFile"] as? [String: Any]
                guard let type = file?["NSURLTypeIdentifierKey"] as? String, kind == nil || kind == type else { return nil }
                kind = type
                if let identity = match["Identity"] as? Data, identity.count == 20 {
                    parts.append("hash.sha1(0, filesize) == \"\(identity.map { String(format: "%02x", $0) }.joined())\"")
                    here = 1000
                } else if let pattern = match["Pattern"] as? String, pattern.count % 2 == 0, !pattern.isEmpty, pattern.allSatisfy(\.isHexDigit) {
                    let name = "$p\(words.count)"
                    words.append("\(name) = { \(pattern) }")
                    parts.append(name)
                    here = pattern.count / 2
                } else {
                    return nil
                }
            }
            if all { weight += here } else { least = min(least, here) }
        }
        if !all { weight += least == .max ? 0 : least }
        guard !parts.isEmpty else { return nil }
        return "(" + parts.joined(separator: all ? " and " : " or ") + ")"
    }

    // MARK: The database

    private mutating func read(database path: String) {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        // Nothing is written beside it, and nobody else writes to it while it is open.
        let place = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?immutable=1"
        guard sqlite3_open_v2(place, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return }
        func rows(_ question: String, _ row: (OpaquePointer) -> Void) {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(connection, question, -1, &statement, nil) == SQLITE_OK, let statement else { return }
            var count = 0
            while sqlite3_step(statement) == SQLITE_ROW, count < 200_000 {
                row(statement)
                count += 1
            }
        }
        rows("SELECT team_id FROM blocked_teams") { row in
            if let text = sqlite3_column_text(row, 0) { teams.insert(String(cString: text)) }
        }
        rows("SELECT hash FROM blocked_hashes") { row in
            let size = Int(sqlite3_column_bytes(row, 0))
            if size >= 20, let bytes = sqlite3_column_blob(row, 0) { programs.insert(Data(bytes: bytes, count: 20)) }
        }
    }
}
