import Foundation

/// Who gave an answer. It stays with the answer, because the person may change who answers in the middle.
public struct ChatAuthor: Codable, Sendable, Hashable {
    public let provider: ChatProvider
    /// The exact name of the model, as the provider writes it. Empty when the provider chose by itself.
    public let model: String
    /// The same name, as people read it.
    public let name: String
    public init(_ provider: ChatProvider, model: String = "", name: String = "") {
        self.provider = provider
        self.model = model
        self.name = name
    }
}

public struct ChatMessage: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let mine: Bool
    public let text: String
    public let actions: [ChatAction]
    public let date: Date
    public let author: ChatAuthor?
    public init(mine: Bool, text: String, actions: [ChatAction] = [], author: ChatAuthor? = nil, date: Date = Date()) {
        id = UUID()
        self.mine = mine
        self.text = text
        self.actions = actions
        self.author = author
        self.date = date
    }
}

extension ChatMessage: Codable {
    private enum Key: String, CodingKey { case id, mine, text, actions, date, author }
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        id = try box.decode(UUID.self, forKey: .id)
        mine = try box.decode(Bool.self, forKey: .mine)
        text = try box.decode(String.self, forKey: .text)
        date = try box.decode(Date.self, forKey: .date)
        // A newer Brisa may know other actions and other providers. The words are still worth reading.
        let marks = (try? box.decodeIfPresent([String].self, forKey: .actions)) ?? nil
        actions = (marks ?? []).compactMap { ChatAction(Substring($0)) }
        author = (try? box.decodeIfPresent(ChatAuthor.self, forKey: .author)) ?? nil
    }
    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(id, forKey: .id)
        try box.encode(mine, forKey: .mine)
        try box.encode(text, forKey: .text)
        try box.encode(date, forKey: .date)
        if !actions.isEmpty { try box.encode(actions.map(\.mark), forKey: .actions) }
        try box.encodeIfPresent(author, forKey: .author)
    }
}

/// What was said, from the first question to the last answer.
public struct Conversation: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    /// The first question, until the person writes another one.
    public private(set) var title: String
    public let created: Date
    public private(set) var updated: Date
    public private(set) var messages: [ChatMessage]

    public init(now: Date = Date()) {
        id = UUID()
        title = ""
        created = now
        updated = now
        messages = []
    }

    public mutating func add(_ message: ChatMessage) {
        if title.isEmpty && message.mine { title = Self.title(message.text) }
        messages.append(message)
        updated = message.date
    }

    /// A question without an answer goes back to the field, so that nothing has to be typed again.
    public mutating func takeBack() -> String? {
        guard let last = messages.last, last.mine else { return nil }
        messages.removeLast()
        if messages.isEmpty { title = "" }
        return last.text
    }

    public mutating func rename(_ name: String) {
        let name = Self.title(name, limit: 80)
        if !name.isEmpty { title = name }
    }

    /// Everyone who answered, in the order they arrived.
    public var authors: [ChatProvider] {
        var list = [ChatProvider]()
        for message in messages {
            if let provider = message.author?.provider, !list.contains(provider) { list.append(provider) }
        }
        return list
    }

    static func title(_ text: String, limit: Int = 60) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        var title = ""
        for word in words {
            if title.count + word.count + 1 > limit { return title.isEmpty ? String(word.prefix(limit)) + "…" : title + "…" }
            title += (title.isEmpty ? "" : " ") + word
        }
        return title
    }
}

/// Conversations on this Mac, one file each, in a folder that only the person can open. Nothing here goes anywhere.
public struct ConversationStore: Sendable {
    public let folder: URL
    public init(_ folder: URL) { self.folder = folder }

    public enum Problem: Error, Sendable { case notAFolder, notWritten }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    /// What is in this place, without following a link.
    private static func kind(_ path: String) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
    }

    private func names() -> [String] {
        guard Self.kind(folder.path) == .typeDirectory else { return [] }
        let all = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return all.filter { $0.hasSuffix(".json") && UUID(uuidString: String($0.dropLast(5))) != nil }
    }

    /// The most recent first. A file that cannot be read is counted and left where it is.
    public func all() -> (list: [Conversation], damaged: Int) {
        var list = [Conversation]()
        var damaged = 0
        for name in names() {
            if let item = UUID(uuidString: String(name.dropLast(5))).flatMap(read) { list.append(item) } else { damaged += 1 }
        }
        return (list.sorted { $0.updated > $1.updated }, damaged)
    }

    public func read(_ id: UUID) -> Conversation? {
        let path = file(id).path
        guard Self.kind(path) == .typeRegular, let data = FileManager.default.contents(atPath: path), data.count < 50_000_000,
            let item = try? Self.decoder.decode(Conversation.self, from: data), item.id == id
        else { return nil }
        return item
    }

    /// Written beside and put in place in one step, so that a file is never left half written.
    public func save(_ item: Conversation) throws {
        let fm = FileManager.default
        try prepare()
        let data = try Self.encoder.encode(item)
        let draft = folder.appendingPathComponent("." + UUID().uuidString)
        guard fm.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Problem.notWritten }
        guard rename(draft.path, file(item.id).path) == 0 else {
            try? fm.removeItem(at: draft)
            throw Problem.notWritten
        }
    }

    private func prepare() throws {
        let fm = FileManager.default
        switch Self.kind(folder.path) {
        case nil:
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        case .typeDirectory?: break
        default: throw Problem.notAFolder
        }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    public func remove(_ id: UUID) throws {
        guard Self.kind(file(id).path) != nil else { return }
        try FileManager.default.removeItem(at: file(id))
    }

    /// Every conversation, also those that cannot be read. Nothing else that may be in the folder.
    public func removeAll() throws {
        for name in names() { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
