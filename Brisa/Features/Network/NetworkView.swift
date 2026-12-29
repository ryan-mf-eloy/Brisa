import BrisaCore
import SwiftUI

struct NetworkView: View {
    @State private var network = NetworkMonitor()
    @State private var timeout = false
    @State private var attempt = 0
    @Environment(Monitor.self) private var monitor
    private func label(_ state: RouteState) -> String {
        switch state {
        case .available: "Rota disponível"
        case .offline: "Sem conexão"
        case .requiresConnection: "Requer conexão"
        case .unknown: "Estado indisponível"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Diagnóstico de rede") {
                Button("Ajustes de Rede") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(ActionStyle())
            }
            if let route = network.route {
                status(route)
            } else if timeout {
                EmptyPane(
                    symbol: "network", title: "Sem resposta do macOS",
                    text: "O sistema ainda não informou uma rota. Não é possível concluir se existe conexão.",
                    tint: Ink.gold
                ) {
                    Button("Tentar novamente") {
                        network.stop()
                        network.start()
                        attempt += 1
                    }.buttonStyle(ActionStyle(primary: true))
                }
            } else {
                ProgressView("Consultando a rota padrão…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 32).padding(.bottom, 28)
            .onAppear { if monitor.visible { network.start() } }
            .onChange(of: monitor.visible) { _, active in if active { network.start() } else { network.stop() } }
            .task(id: monitor.visible ? attempt : -1) {
                timeout = false
                guard monitor.visible else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled && network.route == nil { timeout = true }
            }
            .onDisappear { network.stop() }
    }

    /// Each line completes its turn when the current route supports it.
    private func status(_ route: Route) -> some View {
        let available = route.state == .available
        func track(_ name: String, _ on: Bool) -> WindTrack {
            let value: Double? = available && on ? 1 : nil
            return WindTrack(id: name, value: value, text: value == nil ? "não" : "sim", color: Ink.mint)
        }
        let calm = available && !route.costly && !route.restricted && route.dns
        let tips = route.state.guidance(expensive: route.costly, constrained: route.restricted, dns: route.dns)
        return GeometryReader { geo in
            let height = min(430, max(260, geo.size.height * 0.62))
            VStack(alignment: .leading, spacing: 30) {
                ZStack(alignment: .topLeading) {
                    WindGauge(
                        tracks: [track("IPv4", route.ipv4), track("IPv6", route.ipv6), track("DNS", route.dns)]
                    ) {
                        Image(systemName: available ? "checkmark" : "exclamationmark")
                            .font(.system(size: 30, weight: .medium)).foregroundStyle(available ? Ink.mint : Ink.gold)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(label(route.state)).font(.system(size: 34, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(route.interface + " · atualizado às " + Fmt.time(route.time)).secondaryText(14)
                        if available {
                            HStack(spacing: 22) {
                                Fact("Custo elevado", route.costly ? "Sim" : "Não")
                                Fact("Economia de dados", route.restricted ? "Ativa" : "Inativa")
                            }.padding(.top, 14)
                        }
                    }.padding(.top, 12).frame(width: max(260, geo.size.width - height - 20), alignment: .leading)
                }.frame(height: height).padding(.top, 18)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(tips, id: \.self) { text in
                        Note(text, symbol: "lightbulb", tint: calm ? Ink.mint : Ink.gold)
                    }
                    Note(
                        "Leitura passiva, sem testes externos. Uma rota disponível não comprova acesso à internet, velocidade nem estabilidade.",
                        symbol: "eye")
                }
                Spacer(minLength: 0)
            }
        }
    }
}
