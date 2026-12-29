import BrisaCore
import SwiftUI

struct StorageView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @State private var issues = false
    @State private var confirmReset = false
    @State private var guide = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Armazenamento").pageTitle()
                Spacer()
                if model.status.skipped > 0 {
                    Button("\(model.status.skipped) locais ignorados") { issues = true }
                        .buttonStyle(ActionStyle())
                }
                if model.hasResults {
                    Button("Nova análise") {
                        if model.selected.isEmpty {
                            model.reset()
                            router.search = ""
                        } else {
                            confirmReset = true
                        }
                    }.buttonStyle(ActionStyle()).disabled(model.cleaning)
                    Button("Revisar arquivos") { router.go(.cleanup) }
                        .buttonStyle(ActionStyle(primary: true)).disabled(!model.canReview)
                }
            }
            if let error = model.errorText { Note(error, symbol: "exclamationmark.triangle", tint: Ink.coral) }
            if model.cleaning {
                ProgressView("Movendo itens para a Lixeira…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.busy {
                progress
            } else if model.hasResults {
                metrics
                Explorer().id(model.scanID)
            } else {
                setup
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .sheet(isPresented: $issues) { issueDetails }
        .alert("Descartar a seleção atual?", isPresented: $confirmReset) {
            Button("Cancelar", role: .cancel) {}
            Button("Descartar seleção") {
                model.reset()
                router.search = ""
            }
        } message: {
            Text("Apenas o inventário e as marcações serão descartados. Seus arquivos ficarão intactos.")
        }
    }

    private var setup: some View {
        @Bindable var model = model
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let volume = monitor.disk {
                    HStack {
                        Stat(title: "Espaço usado", value: Fmt.bytes(volume.used))
                        Stat(title: "Espaço livre", value: Fmt.bytes(volume.free), tint: Ink.mint)
                        Stat(title: "Capacidade", value: Fmt.bytes(volume.total))
                    }.padding(20).card()
                }
                HStack(spacing: 16) {
                    mode(false, "Análise rápida", "Escolha pastas específicas.", "folder")
                    mode(true, "Análise profunda", "Mapeie o disco interno acessível.", "chart.pie")
                }
                if model.deep {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Disco de inicialização   /").sectionTitle()
                        Note(
                            "Inclui dados locais acessíveis, inclusive itens de sistema em modo de leitura. O macOS pode pedir acesso a pastas pessoais. Você pode negar e continuar."
                        )
                        Note(
                            "Esta análise pode demorar. Volumes externos, links e arquivos remotos ficam de fora. O acesso de leitura não autoriza a remoção."
                        )
                    }.padding(22).card()
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Locais da análise").sectionTitle()
                            Spacer()
                            Button("Adicionar pasta…") { model.choose() }.buttonStyle(ActionStyle())
                        }
                        ForEach(model.defaults + model.extra, id: \.self) { path in
                            HStack {
                                Toggle(
                                    isOn: Binding(
                                        get: { model.chosen.contains(path) },
                                        set: { value in
                                            if value {
                                                model.chosen.insert(path)
                                            } else {
                                                model.chosen.remove(path)
                                            }
                                        })
                                ) {
                                    Label(
                                        display(path),
                                        systemImage: path.hasSuffix("Applications") ? "app.dashed" : "folder")
                                }.toggleStyle(.checkbox)
                                Spacer()
                                Text(path).secondaryText(12).lineLimit(1).truncationMode(.middle).help(path)
                            }.frame(height: 24)
                        }
                    }.padding(20).card()
                    Note(
                        "O macOS poderá pedir acesso aos locais marcados ao iniciar. Uma negativa não impede a leitura dos demais."
                    )
                }
                HStack {
                    Note("Analisar não move nem apaga arquivos.", symbol: "lock.shield")
                    Button("Iniciar análise") {
                        router.search = ""
                        model.scan()
                    }
                    .buttonStyle(ActionStyle(primary: true)).disabled(!model.deep && model.chosen.isEmpty)
                    .accessibilityIdentifier("start-scan")
                }
            }.padding(.bottom, 12)
        }
    }

    private func display(_ path: String) -> String {
        if path.hasSuffix("Library/Caches") { return "Caches do usuário" }
        if path == "/Applications" { return "Aplicativos" }
        if path == model.home + "/Applications" { return "Aplicativos pessoais" }
        return (path as NSString).lastPathComponent
    }
    private func mode(_ deep: Bool, _ title: String, _ explanation: String, _ icon: String) -> some View {
        Button {
            model.deep = deep
        } label: {
            HStack(spacing: 14) {
                TileIcon(symbol: icon)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(explanation).secondaryText()
                }
                Spacer()
                Image(systemName: model.deep == deep ? "checkmark.circle.fill" : "circle").foregroundStyle(
                    model.deep == deep ? Ink.pink : Ink.muted)
            }.padding(20).card().overlay(
                RoundedRectangle(cornerRadius: 16).strokeBorder(model.deep == deep ? Ink.pink : Color.clear))
        }.buttonStyle(.plain)
    }
    private var progress: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.deep ? "Análise profunda" : "Análise rápida").sectionTitle()
                    Spacer()
                    TimelineView(.periodic(from: model.started, by: 1)) { clock in
                        Text(
                            Duration.seconds(max(0, Int(clock.date.timeIntervalSince(model.started)))).formatted(
                                .time(pattern: .minuteSecond))
                        )
                        .monospacedDigit()
                    }
                }
                Text(model.scope?.roots.joined(separator: "\n") ?? "").secondaryText()
                ProgressView().progressViewStyle(.linear)
                HStack {
                    Stat(title: "Itens examinados", value: String(model.status.visited))
                    Stat(title: "Contabilizado", value: Fmt.bytes(model.status.bytes))
                    Stat(title: "Acessos negados", value: String(model.status.denied), tint: Ink.coral)
                }
                Text(model.status.path).secondaryText().lineLimit(2).truncationMode(.middle)
                Note(
                    "O total será conhecido ao terminar. Você pode navegar pelo Brisa enquanto a análise continua."
                )
                Button(model.cancelling ? "Cancelando…" : "Cancelar análise") { model.cancel() }
                    .buttonStyle(ActionStyle()).disabled(model.cancelling)
            }.padding(24).card()
        }
    }

    private var metrics: some View {
        let info = model.status
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Stat(
                    title: info.cancelled
                        ? "Cancelada · só leitura" : (info.skipped > 0 ? "Cobertura parcial" : "Contabilizado"),
                    value: Fmt.bytes(info.bytes), tint: Ink.violet)
                Stat(title: "Examinados", value: "\(info.visited) itens")
                if model.deep, let disk = monitor.disk {
                    Stat(title: "Diferença para o usado", value: Fmt.bytes(abs(disk.used - info.bytes)))
                }
                Stat(title: model.deep ? "Profunda · leitura" : "Rápida · leitura", value: Fmt.time(info.finished))
            }
            Text(
                info.cancelled
                    ? "Inicie uma nova análise para habilitar a limpeza."
                    : "Bytes alocados estimados. APFS, snapshots, links, acesso restrito e nuvem podem alterar os totais."
            )
            .secondaryText(12)
        }.padding(16).card()
    }

    private var issueDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cobertura da análise").pageTitle()
            Text(
                "\(model.status.denied) acessos negados · \(model.status.skipped) ocorrências. Exibindo até 100 exemplos e a primeira negativa."
            ).secondaryText()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.status.issues.enumerated()), id: \.offset) { _, issue in
                        Text(issue).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
            }
            if model.status.denied > 0 {
                DisclosureGroup("Como liberar acesso, se desejar", isExpanded: $guide) {
                    VStack(alignment: .leading, spacing: 10) {
                        Note(
                            "Em Privacidade e Segurança, confira Arquivos e Pastas. Para locais protegidos, Acesso Total ao Disco é opcional e dá ao Brisa leitura ampla. Reabra o app e analise novamente. Certos locais continuarão protegidos."
                        )
                        Button("Abrir Privacidade e Segurança") {
                            if let url = URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy")
                            {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }.padding(.top, 8)
                }
            }
            Button("Fechar") { issues = false }.keyboardShortcut(.cancelAction)
        }.frame(width: 560, height: 440).padding(24).background(Ink.background)
    }
}
