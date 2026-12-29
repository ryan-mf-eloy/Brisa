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
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Diagnóstico de rede").pageTitle()
                if let route = network.route {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 16) {
                            TileIcon(symbol: "network")
                            Text(label(route.state)).sectionTitle()
                            Spacer()
                            Text("Última atualização · " + Fmt.time(route.time)).secondaryText()
                        }
                        Divider()
                        HStack {
                            Stat(title: "Interface", value: route.interface, tint: Ink.violet)
                            if route.state == .available {
                                Stat(title: "Custo elevado", value: route.costly ? "Sim" : "Não")
                                Stat(title: "Economia de dados", value: route.restricted ? "Ativa" : "Inativa")
                            }
                        }
                        if route.state == .available {
                            HStack {
                                indicator("IPv4", route.ipv4)
                                indicator("IPv6", route.ipv6)
                                indicator("DNS", route.dns)
                            }
                        }
                    }.padding(24).card()
                    Text("Recomendações").sectionTitle()
                    ForEach(
                        route.state.guidance(
                            expensive: route.costly, constrained: route.restricted, dns: route.dns), id: \.self
                    ) { text in
                        Note(text, symbol: "lightbulb", tint: Ink.coral).padding(18).card()
                    }
                } else if timeout {
                    Note(
                        "O macOS ainda não informou uma rota. Não é possível concluir se existe conexão.",
                        tint: Ink.coral)
                    Button("Tentar novamente") {
                        network.stop()
                        network.start()
                        attempt += 1
                    }
                    .buttonStyle(ActionStyle())
                } else {
                    ProgressView("Consultando a rota padrão…").frame(maxWidth: .infinity).padding(40)
                }
                Note(
                    "Leitura passiva do macOS. Uma rota disponível não comprova acesso à internet, velocidade, latência ou estabilidade. Nenhum teste externo foi enviado."
                )
                Button("Abrir Ajustes de Rede") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(ActionStyle())
            }.padding(.horizontal, 24).padding(.bottom, 24)
        }.onAppear { if monitor.visible { network.start() } }
            .onChange(of: monitor.visible) { _, active in if active { network.start() } else { network.stop() } }
            .task(id: monitor.visible ? attempt : -1) {
                timeout = false
                guard monitor.visible else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled && network.route == nil { timeout = true }
            }
            .onDisappear { network.stop() }
    }
    private func indicator(_ title: String, _ yes: Bool) -> some View {
        Label(
            title + (yes ? " disponível" : " não indicado"), systemImage: yes ? "checkmark.circle" : "minus.circle"
        )
        .foregroundStyle(yes ? Ink.mint : Ink.muted).frame(maxWidth: .infinity, alignment: .leading)
    }
}
