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

    public func guidance(expensive: Bool, constrained: Bool, dns: Bool) -> [String] {
        switch self {
        case .unknown: return ["O sistema ainda não informou a rota padrão."]
        case .offline: return ["Não há uma rota disponível. Confira o Wi-Fi ou o cabo nos Ajustes de Rede."]
        case .requiresConnection:
            return ["A rota depende de uma conexão. Verifique se a rede exige autenticação ou ativação."]
        case .available:
            var tips = [String]()
            if constrained { tips.append("Economia de dados ativa. Adie sincronizações grandes, se possível.") }
            if expensive {
                tips.append(
                    "O sistema indica uma rede de custo elevado. Considere outra conexão antes de grandes downloads."
                )
            }
            if !dns {
                tips.append(
                    "A rota não indica suporte a DNS. Se sites não abrirem pelo nome, confira os ajustes de DNS com o responsável pela rede."
                )
            }
            return tips.isEmpty ? ["Nenhuma restrição identificada na rota atual."] : tips
        }
    }
}
