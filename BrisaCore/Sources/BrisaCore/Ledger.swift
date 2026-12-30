import Foundation

/// Something the person knows and trusts. It is only that file, as it is now: when it changes, Brisa asks again.
public struct Trusted: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let path: String
    public let name: String
    public let mark: String
    public let date: Date
    public init(_ finding: Finding, mark: String, date: Date = Date()) {
        id = UUID()
        path = finding.path
        name = finding.name
        self.mark = mark
        self.date = date
    }
}

/// One scan that ended, or one arrival with something to say.
public struct ScanRecord: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable { case quick, full, chosen, live, scheduled }
    public let id: UUID
    public let kind: Kind
    public let date: Date
    public let seconds: Double
    public let count: ScanCount
    public let findings: [Finding]
    /// More were found than the ones kept here.
    public let found: Int
    public let stopped: Bool
    /// Some folders were left out, because macOS would ask about each one.
    public let partial: Bool
    public let target: String?
    public init(
        kind: Kind, date: Date, seconds: Double, count: ScanCount, findings: [Finding], stopped: Bool = false, partial: Bool = false, target: String? = nil
    ) {
        id = UUID()
        self.kind = kind
        self.date = date
        self.seconds = seconds
        var count = count
        count.path = ""
        self.count = count
        self.findings = Array(findings.prefix(40))
        found = findings.count
        self.stopped = stopped
        self.partial = partial
        self.target = target
    }
    public var threats: Int { findings.count { $0.level == .malware } }
}

/// What the person trusts and what was checked, in one file that only the person can read. It never leaves the Mac.
public struct Ledger: Codable, Sendable, Equatable {
    public var trusted = [Trusted]()
    public var records = [ScanRecord]()
    /// What arrived with something wrong and is still waiting for an answer.
    public var waiting = [Finding]()
    public static let most = 60

    public init() {}
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // One part that does not open does not take the others with it.
        trusted = (try? box.decode([Trusted].self, forKey: .trusted)) ?? []
        records = (try? box.decode([ScanRecord].self, forKey: .records)) ?? []
        waiting = (try? box.decode([Finding].self, forKey: .waiting)) ?? []
    }

    /// - Parameter mark: computed only when the name and the place are already the same.
    public func trusts(_ finding: Finding, mark: (Finding) -> String?) -> Bool {
        let candidates = trusted.filter { $0.name == finding.name && $0.path == finding.path }
        guard !candidates.isEmpty, let mark = mark(finding) else { return false }
        return candidates.contains { $0.mark == mark }
    }

    public mutating func trust(_ finding: Finding, mark: String) {
        trusted.removeAll { $0.name == finding.name && $0.path == finding.path }
        trusted.insert(Trusted(finding, mark: mark), at: 0)
        waiting.removeAll { $0.id == finding.id }
    }
    public mutating func add(_ record: ScanRecord) {
        records.insert(record, at: 0)
        if records.count > Self.most { records.removeLast(records.count - Self.most) }
    }

    public static func load(_ path: String) -> Ledger {
        FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger()
    }
    public func save(_ path: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }
}

/// When Brisa scans without being asked. Off until the person chooses it.
public enum ScanPace: String, CaseIterable, Sendable, Identifiable {
    case never = "Never"
    case daily = "Every day"
    case weekly = "Every week"
    case monthly = "Every month"
    public var id: Self { self }
    private var days: Double? {
        switch self {
        case .never: nil
        case .daily: 1
        case .weekly: 7
        case .monthly: 30
        }
    }
    /// - Parameter since: the last wide scan, or the moment the person chose the pace.
    public func due(since: Date, now: Date = Date()) -> Bool {
        guard let days else { return false }
        // A clock that went back does not stop the scans for ever.
        return since > now.addingTimeInterval(86_400) || now.timeIntervalSince(since) >= days * 86_400 - 3600
    }
}
