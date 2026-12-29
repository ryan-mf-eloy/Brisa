import Foundation

public struct Ticks: Sendable, Equatable {
    public let user, system, nice, idle: UInt64

    public init(user: UInt64, system: UInt64, nice: UInt64, idle: UInt64) {
        self.user = user
        self.system = system
        self.nice = nice
        self.idle = idle
    }

    public func percent(since old: Ticks?) -> Double? {
        guard let old, user >= old.user, system >= old.system, nice >= old.nice, idle >= old.idle else {
            return nil
        }
        let busy = Double(user - old.user) + Double(system - old.system) + Double(nice - old.nice)
        let delta = busy + Double(idle - old.idle)
        return delta > 0 ? 100 * busy / delta : nil
    }
}

public enum Metrics {
    public static func memory(
        anonymous: Int64, purgeable: Int64, wired: Int64, compressed: Int64,
        page: Int64, total: Int64
    ) -> Int64? {
        guard total > 0, page > 0, min(anonymous, purgeable, wired, compressed) >= 0 else { return nil }
        let pages = Double(max(0, anonymous - purgeable)) + Double(wired) + Double(compressed)
        let bytes = pages * Double(page)
        return bytes >= Double(total) ? total : Int64(bytes)
    }

    public static func processCPU(seconds: Double, previous: Double, elapsed: Double) -> Double? {
        guard elapsed > 0, seconds >= previous, previous >= 0 else { return nil }
        let value = (seconds - previous) / elapsed * 100
        return value.isFinite ? value : nil
    }
}

public enum RouteState: Sendable {
    case available, offline, requiresConnection, unknown

    /// One short sentence about what the current route means, only from what was observed.
    public func guidance(expensive: Bool, constrained: Bool, dns: Bool) -> [String] {
        switch self {
        case .unknown: return ["macOS has not reported a default route yet."]
        case .offline: return ["Check Wi-Fi or the cable."]
        case .requiresConnection: return ["This network may need a sign-in or activation."]
        case .available:
            var tips = [String]()
            if constrained { tips.append("Low Data Mode is on. Large syncs may wait.") }
            if expensive { tips.append("Metered network. Avoid large downloads.") }
            if !dns { tips.append("No DNS on this route. Sites may not open by name.") }
            return tips
        }
    }
}
