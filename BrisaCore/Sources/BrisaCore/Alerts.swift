import Foundation

/// What deserves to interrupt the person, and nothing else does.
public enum AlertKind: String, Codable, CaseIterable, Sendable {
    case processor, memory, space, heat, battery, drive, connection, block, threat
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
    public init(kind: AlertKind, level: AlertLevel, title: String, text: String, date: Date = Date(), read: Bool = false) {
        id = UUID()
        self.kind = kind
        self.level = level
        self.title = title
        self.text = text
        self.date = date
        self.read = read
    }
}
