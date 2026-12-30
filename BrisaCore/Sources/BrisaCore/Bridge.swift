import Foundation

/// Lets an assistant the person already uses read Brisa, through the Model Context Protocol. The assistant opens Brisa
/// and asks. Every tool only reads: there is none to end a process, move a file or change a setting.
public struct Bridge: Sendable {
    public struct Tool: Sendable {
        let name, title, about: String
        /// Name of the only argument, with the values it accepts.
        let choice: (name: String, values: [String])?
        let run: @Sendable (String?) async -> String
        public init(
            _ name: String, title: String, about: String, choice: (name: String, values: [String])? = nil,
            run: @escaping @Sendable (String?) async -> String
        ) {
            self.name = name
            self.title = title
            self.about = about
            self.choice = choice
            self.run = run
        }
    }
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    let version: String
    let tools: [Tool]

    public init(version: String, tools: [Tool]) {
        self.version = version
        self.tools = tools
    }

    /// One message per line, in both directions. Notifications have no answer.
    public func answer(_ line: String) async -> String? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let message = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Not JSON"]])
        }
        guard let id = message["id"], !(id is NSNull) else { return nil }
        guard let method = message["method"] as? String else { return nil }
        let given = message["params"] as? [String: Any] ?? [:]
        func reply(_ result: [String: Any]) -> String? {
            Self.encode(["jsonrpc": "2.0", "id": id, "result": result])
        }
        func fail(_ code: Int, _ reason: String) -> String? {
            Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": reason]])
        }
        switch method {
        case "initialize":
            let asked = given["protocolVersion"] as? String ?? ""
            return reply([
                "protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "brisa", "title": "Brisa", "version": version],
                "instructions":
                    "Live readings of the Mac where this runs. Read only. To end a process or clean files, tell the person to do it in Brisa, which asks for confirmation.",
            ])
        case "ping": return reply([:])
        case "tools/list": return reply(["tools": tools.map(Self.describe)])
        case "tools/call":
            guard let tool = tools.first(where: { $0.name == given["name"] as? String }) else {
                return fail(-32602, "Unknown tool")
            }
            let arguments = given["arguments"] as? [String: Any] ?? [:]
            let value = tool.choice.flatMap { arguments[$0.name] as? String }
            if let value, let choice = tool.choice, !choice.values.contains(value) {
                return reply(Self.content("\(choice.name) must be one of: " + choice.values.joined(separator: ", "), true))
            }
            return reply(Self.content(await tool.run(value), false))
        default: return fail(-32601, "Unknown method")
        }
    }

    /// What an assistant says when it opens Brisa, to test the way without an assistant.
    public static let hello = [
        #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"\#(versions[0])","capabilities":{},"clientInfo":{"name":"brisa","version":"1"}}}"#,
        #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
    ].joined(separator: "\n") + "\n"

    /// The names of the tools in the answer to `hello`. Empty when Brisa did not answer as an assistant expects.
    public static func tools(in lines: String) -> [String] {
        for line in lines.split(separator: "\n") {
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                (message["id"] as? NSNumber)?.intValue == 2, let result = message["result"] as? [String: Any]
            else { continue }
            return (result["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        return []
    }

    private static func content(_ text: String, _ failed: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": failed]
    }

    private static func describe(_ tool: Tool) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "additionalProperties": false]
        schema["properties"] =
            tool.choice.map { [$0.name: ["type": "string", "enum": $0.values] as [String: Any]] } ?? [String: Any]()
        return [
            "name": tool.name, "title": tool.title, "description": tool.about, "inputSchema": schema,
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false],
        ]
    }

    private static func encode(_ object: [String: Any]) -> String? {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) }
    }
}

/// How each assistant is told about Brisa. The person runs the command: Brisa does not edit the files of other apps.
public enum Assistant: String, CaseIterable, Sendable, Identifiable {
    case claude = "Claude"
    case chatgpt = "ChatGPT"
    case gemini = "Gemini"
    public var id: Self { self }

    public var site: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai/new")!
        case .chatgpt: URL(string: "https://chatgpt.com/")!
        case .gemini: URL(string: "https://gemini.google.com/app")!
        }
    }

    /// For the Terminal. `program` is the path of the executable inside the app.
    public func command(_ program: String) -> String {
        let quoted = "'" + program.replacingOccurrences(of: "'", with: "'\\''") + "'"
        switch self {
        case .claude: return "claude mcp add --transport stdio --scope user brisa -- \(quoted) mcp"
        case .chatgpt: return "codex mcp add brisa -- \(quoted) mcp"
        case .gemini: return "gemini mcp add -s user brisa \(quoted) mcp"
        }
    }

    /// For the settings file of the Claude app, which has no command of its own.
    public static func settings(_ program: String) -> String {
        let object = ["mcpServers": ["brisa": ["command": program, "args": ["mcp"]] as [String: Any]]]
        let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
