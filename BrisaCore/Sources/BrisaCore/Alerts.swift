import Foundation

/// What deserves to interrupt the person, and nothing else does.
public enum AlertKind: String, Codable, CaseIterable, Sendable {
    case processor, memory, space, heat, battery, drive, connection, block, threat

    public var group: AlertGroup {
        switch self {
        case .processor, .memory, .heat: .performance
        case .space, .drive, .battery: .hardware
        case .connection, .block: .connection
        case .threat: .security
        }
    }
}

/// The person chooses by subject, not alert by alert.
public enum AlertGroup: String, CaseIterable, Sendable, Identifiable {
    case performance, hardware, connection, security
    public var id: Self { self }
    public var title: String {
        switch self {
        case .performance: "Performance and heat"
        case .hardware: "Disk and battery"
        case .connection: "Connection"
        case .security: "Security"
        }
    }
}

public enum AlertLevel: Int, Codable, Comparable, Sendable {
    case info, warning, urgent
    public static func < (a: AlertLevel, b: AlertLevel) -> Bool { a.rawValue < b.rawValue }
}

/// One thing that happened, kept so that the person can read it later.
public struct AlertNote: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: AlertKind
    public let level: AlertLevel
    public let title: String
    public let text: String
    public let date: Date
    public var read: Bool
    /// What is being followed, so that the end of it finds this note. Alerts of other parts of the app have none.
    public let key: String?
    /// When it was over. The same as `date` when nobody knows, because Brisa was closed.
    public var ended: Date?
    /// Made for a test. The interface always says so.
    public let sample: Bool

    public init(
        kind: AlertKind, level: AlertLevel, title: String, text: String, date: Date = Date(), read: Bool = false,
        key: String? = nil, sample: Bool = false
    ) {
        id = UUID()
        self.kind = kind
        self.level = level
        self.title = title
        self.text = text
        self.date = date
        self.read = read
        self.key = key
        self.sample = sample
    }
}

/// The list of alerts and what was already said, as they stay between two openings of the app.
public struct AlertLog: Codable, Equatable, Sendable {
    /// Enough for weeks. The list is for reading, not an archive.
    public static let limit = 60
    public static let age: TimeInterval = 30 * 86400
    /// The same words again within this time are the same alert.
    static let echo: TimeInterval = 6 * 3600

    public private(set) var notes = [AlertNote]()
    public var memory = AlertMemory()
    /// What the person does not want to hear about again, with the name to show.
    public private(set) var muted = [String: String]()

    public init() {}
    public var unread: Int { notes.count { !$0.read } }

    /// False when it only repeats what is already in the list.
    @discardableResult public mutating func add(_ note: AlertNote) -> Bool {
        let repeated = notes.contains {
            $0.kind == note.kind && $0.title == note.title && $0.text == note.text && $0.ended == nil
                && abs(note.date.timeIntervalSince($0.date)) < Self.echo
        }
        guard !repeated else { return false }
        notes.insert(note, at: 0)
        trim(note.date)
        return true
    }
    public mutating func trim(_ now: Date) {
        notes.removeAll { now.timeIntervalSince($0.date) > Self.age }
        if notes.count > Self.limit { notes.removeLast(notes.count - Self.limit) }
        memory.trim(now)
    }

    /// Closes every open note about something that is over, because one that got worse has two. What is over needs no
    /// attention, so it counts as read. Gives the newest one.
    @discardableResult public mutating func end(_ key: String, at date: Date?) -> AlertNote? {
        let open = notes.indices.filter { notes[$0].key == key && notes[$0].ended == nil }
        for index in open {
            notes[index].ended = date ?? notes[index].date
            notes[index].read = true
        }
        return open.first.map { notes[$0] }
    }

    public mutating func read(_ id: UUID) {
        if let index = notes.firstIndex(where: { $0.id == id }) { notes[index].read = true }
    }
    public mutating func readAll() { for index in notes.indices { notes[index].read = true } }
    public mutating func remove(_ id: UUID) { notes.removeAll { $0.id == id } }
    public mutating func clear() { notes = [] }

    public mutating func mute(_ key: String, name: String) {
        muted[key] = name
        for index in notes.indices where notes[index].key == key { notes[index].read = true }
    }
    public mutating func unmuteAll() { muted = [:] }
}

/// A private file: only this account reads it, and a broken one starts again instead of stopping the app.
public struct AlertFile: Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    public func load(now: Date = Date()) -> AlertLog {
        guard let data = try? Data(contentsOf: url), data.count < 2_000_000,
            var log = try? JSONDecoder().decode(AlertLog.self, from: data)
        else { return AlertLog() }
        log.trim(now)
        return log
    }

    @discardableResult public func save(_ log: AlertLog) -> Bool {
        guard let data = try? JSONEncoder().encode(log) else { return false }
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }
}
