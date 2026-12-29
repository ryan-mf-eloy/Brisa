import Foundation

/// Tells an assistant about Brisa by writing in its own settings file, after a click of the person. The rest of the file
/// keeps the same content, and a copy of it is kept beside.
public enum Connector: String, CaseIterable, Sendable, Identifiable {
    case claudeApp, claudeCode, codex, antigravity, geminiCommand
    public var id: Self { self }

    public var name: String {
        switch self {
        case .claudeApp: "Claude app"
        case .claudeCode: "Claude Code"
        case .codex: "ChatGPT and Codex"
        case .antigravity: "Antigravity"
        case .geminiCommand: "Gemini CLI"
        }
    }
    public var assistant: Assistant {
        switch self {
        case .claudeApp, .claudeCode: .claude
        case .codex: .chatgpt
        case .antigravity, .geminiCommand: .gemini
        }
    }
    /// A folder or file that exists only when the person has the assistant.
    public func traces(_ home: String) -> [String] {
        switch self {
        case .claudeApp: ["/Applications/Claude.app", home + "/Library/Application Support/Claude"]
        case .claudeCode: [home + "/.claude.json"]
        case .codex: [home + "/.codex", "/Applications/ChatGPT.app", "/Applications/Codex.app"]
        case .antigravity: [home + "/.gemini/config", "/Applications/Antigravity.app"]
        case .geminiCommand: [home + "/.gemini/settings.json"]
        }
    }
    /// What the person has to do for the assistant to notice.
    public var next: String {
        switch self {
        case .claudeApp: "Quit Claude and open it again."
        case .claudeCode, .geminiCommand: "Open a new session."
        case .codex: "Open a new chat. In the app, quit it and open it again."
        case .antigravity: "Quit Antigravity and open it again."
        }
    }

    public enum Problem: Error, Sendable { case unreadable }
    public enum State: Sendable, Equatable { case off, on, moved }

    public func file(_ home: String) -> String {
        switch self {
        case .claudeApp: home + "/Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode: home + "/.claude.json"
        case .codex: home + "/.codex/config.toml"
        case .antigravity: home + "/.gemini/config/mcp_config.json"
        case .geminiCommand: home + "/.gemini/settings.json"
        }
    }

    /// `moved` means that it points to another copy of Brisa.
    public func state(_ text: String, program: String) -> State {
        if self == .codex {
            guard let table = Self.table(text) else { return .off }
            return text[table].contains("command = " + Self.quoted(program)) ? .on : .moved
        }
        guard let entry = ((try? Self.object(text))?["mcpServers"] as? [String: Any])?["brisa"] as? [String: Any] else { return .off }
        return entry["command"] as? String == program ? .on : .moved
    }

    public func adding(_ text: String, program: String) throws -> String {
        if self == .codex {
            // Written in one line, the table cannot grow, and a second one would make the whole file invalid.
            let closed = text.split(whereSeparator: \.isNewline).contains {
                $0.range(of: #"^\s*"?mcp_servers"?\s*(=|\.\s*"?brisa"?\s*(=|\.))"#, options: .regularExpression) != nil
            }
            guard !closed else { throw Problem.unreadable }
            let rest = try removing(text)
            let gap = rest.isEmpty || rest.hasSuffix("\n\n") ? "" : rest.hasSuffix("\n") ? "\n" : "\n\n"
            return rest + gap + "[mcp_servers.brisa]\ncommand = \(Self.quoted(program))\nargs = [\"mcp\"]\n"
        }
        var object = try Self.object(text)
        guard object["mcpServers"] == nil || object["mcpServers"] is [String: Any] else { throw Problem.unreadable }
        var servers = object["mcpServers"] as? [String: Any] ?? [:]
        servers["brisa"] = ["command": program, "args": ["mcp"]] as [String: Any]
        object["mcpServers"] = servers
        return try Self.text(object)
    }

    public func removing(_ text: String) throws -> String {
        if self == .codex {
            guard let table = Self.table(text) else { return text }
            var text = text
            text.removeSubrange(table)
            return text
        }
        var object = try Self.object(text)
        guard var servers = object["mcpServers"] as? [String: Any], servers["brisa"] != nil else { return text }
        servers["brisa"] = nil
        object["mcpServers"] = servers
        return try Self.text(object)
    }

    private static func object(_ text: String) throws -> [String: Any] {
        guard text.contains(where: { !$0.isWhitespace }) else { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw Problem.unreadable }
        return object
    }
    private static func text(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// From the title of the table of Brisa to the next one, which may not be of Brisa.
    private static func table(_ text: String) -> Range<String.Index>? {
        var start: String.Index?
        // Comments right before the next table are about that one.
        var last = text.startIndex
        var place = text.startIndex
        while place < text.endIndex {
            let end = text[place...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
            let line = text[place..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") {
                let own = line == "[mcp_servers.brisa]" || line.hasPrefix("[mcp_servers.brisa.")
                if start == nil && own { start = place } else if let start, !own { return start..<last }
            }
            if !line.isEmpty && !line.hasPrefix("#") { last = end }
            place = end
        }
        return start.map { $0..<last }
    }
}
