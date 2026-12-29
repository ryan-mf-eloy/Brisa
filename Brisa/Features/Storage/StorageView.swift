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
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Armazenamento") {
                if model.status.skipped > 0 && !model.busy {
                    Button {
                        issues = true
                    } label: {
                        Label(
                            model.status.skipped == 1
                                ? "1 local ignorado" : Fmt.count(model.status.skipped) + " locais ignorados",
                            systemImage: "exclamationmark.triangle")
                    }.buttonStyle(ActionStyle(quiet: true))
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
                EmptyPane(
                    symbol: "trash", title: "Enviando itens à Lixeira",
                    text: "Uma nova análise fica disponível quando o envio terminar.", tint: Ink.mint
                ) {
                    Button("Acompanhar envio") { router.go(.cleanup) }.buttonStyle(ActionStyle(primary: true))
                }
            } else if model.busy {
                progress
            } else if model.hasResults {
                metrics
                Explorer().id(model.scanID)
            } else {
                setup
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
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

    // MARK: Before the analysis

    private var setup: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 0) {
            if let volume = monitor.disk { VolumeStats(volume: volume).padding(.top, 10).padding(.bottom, 34) }
            HStack(spacing: 16) {
                Segmented(
                    label: "Tipo de análise", options: [(false, "Análise rápida"), (true, "Análise profunda")],
                    selection: $model.deep)
                Text(model.deep ? "Todo o disco interno que estiver acessível." : "Somente as pastas marcadas.")
                    .secondaryText().lineLimit(1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.deep { depth } else { places }
                }.padding(.top, 14)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 18) {
                Button("Iniciar análise") {
                    router.search = ""
                    model.scan()
                }
                .buttonStyle(ActionStyle(primary: true)).disabled(!model.deep && model.chosen.isEmpty)
                .accessibilityIdentifier("start-scan")
                Text(
                    "Só leitura: nada é movido nem apagado. O macOS pode pedir acesso a algumas pastas. Se você negar, a análise continua nas demais."
                ).secondaryText(12).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520, alignment: .leading)
            }.padding(.top, 16)
        }
    }

    private var depth: some View {
        VStack(alignment: .leading, spacing: 14) {
            Note("Pode demorar. Você continua usando o Brisa e cancela quando quiser.", symbol: "clock")
            Note(
                "Itens do sistema aparecem só para consulta. Poder ler um arquivo não autoriza a remoção.",
                symbol: "lock")
            Note("Volumes externos, links e arquivos que só existem na nuvem ficam de fora.", symbol: "externaldrive")
        }.padding(.vertical, 6)
    }

    private var places: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.defaults + model.extra, id: \.self) { path in
                HStack(spacing: 10) {
                    Toggle(
                        isOn: Binding(
                            get: { model.chosen.contains(path) },
                            set: { value in
                                if value { model.chosen.insert(path) } else { model.chosen.remove(path) }
                            })
                    ) {
                        HStack(spacing: 9) {
                            Image(systemName: path.hasSuffix("Applications") ? "app.dashed" : "folder")
                                .foregroundStyle(Ink.muted).frame(width: 20)
                            Text(display(path)).fontWeight(.medium)
                            Text(Fmt.path(path, home: model.home)).secondaryText(12).lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                    }.toggleStyle(MarkToggle()).help(path)
                    if model.extra.contains(path) {
                        Button {
                            model.removeExtra(path)
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Ink.muted).frame(width: 24, height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Retirar da lista")
                            .accessibilityLabel("Retirar \(display(path)) da lista")
                    }
                }.padding(.horizontal, 10).frame(height: 40).rowSurface()
            }
            Button {
                model.choose()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 17)
                    Text("Adicionar pasta…").fontWeight(.medium)
                    Text("ou arraste do Finder").secondaryText(12)
                    Spacer(minLength: 0)
                }.foregroundStyle(Ink.muted).padding(.horizontal, 10).frame(height: 40).contentShape(Rectangle())
                    .rowSurface()
            }.buttonStyle(.plain).accessibilityLabel("Adicionar pasta…")
        }
        .padding(.horizontal, -10)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
    }

    private func display(_ path: String) -> String {
        if path.hasSuffix("Library/Caches") { return "Caches do usuário" }
        if path == "/Applications" { return "Aplicativos" }
        if path == model.home + "/Applications" { return "Aplicativos pessoais" }
        return (path as NSString).lastPathComponent
    }

    // MARK: During the analysis

    private var progress: some View {
        let info = model.status
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindProgress().frame(width: 300, height: 170)
            Figure(Fmt.count(info.visited), size: 46).monospacedDigit().padding(.top, 26)
            Text(info.visited == 1 ? "item examinado" : "itens examinados").secondaryText(14)
            HStack(spacing: 22) {
                Fact("Contabilizado", Fmt.bytes(info.bytes))
                TimelineView(.periodic(from: model.started, by: 1)) { clock in
                    Fact(
                        "Tempo",
                        Duration.seconds(max(0, Int(clock.date.timeIntervalSince(model.started)))).formatted(
                            .time(pattern: .minuteSecond)))
                }
                if info.denied > 0 { Fact("Acessos negados", Fmt.count(info.denied), tint: Ink.coral) }
            }.padding(.top, 20)
            Text(info.path.isEmpty ? " " : Fmt.path(info.path, home: model.home)).secondaryText(12)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520).padding(.top, 10)
            Button(model.cancelling ? "Cancelando…" : "Cancelar análise") { model.cancel() }
                .buttonStyle(ActionStyle()).disabled(model.cancelling).padding(.top, 26)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: After the analysis

    private var metrics: some View {
        let info = model.status
        return HStack(spacing: 24) {
            Fact(
                info.cancelled ? "Parcial, só leitura" : info.skipped > 0 ? "Cobertura parcial" : "Contabilizado",
                Fmt.bytes(info.bytes), tint: info.cancelled || info.skipped > 0 ? Ink.gold : Ink.violet)
            if let ready = model.overview { Fact("Para revisar", Fmt.bytes(ready.eligibleBytes), tint: Ink.pink) }
            Fact("Examinados", Fmt.items(info.visited))
            Fact(info.cancelled ? "Cancelada às" : "Concluída às", Fmt.time(info.finished))
            InfoTip(explanation)
            Spacer(minLength: 0)
        }.frame(height: 24)
    }

    private var explanation: String {
        var text =
            "Os tamanhos são o espaço alocado estimado. APFS, snapshots, links, acesso restrito e nuvem podem alterar os totais."
        if model.deep, let disk = monitor.disk {
            text += " A diferença para o espaço usado do disco é de \(Fmt.bytes(abs(disk.used - model.status.bytes)))."
        }
        if model.status.cancelled { text += " Inicie uma nova análise para habilitar a limpeza." }
        return text
    }

    private var issueDetails: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cobertura da análise").pageTitle()
            Text(
                "\(Fmt.count(model.status.skipped)) ocorrências, \(Fmt.count(model.status.denied)) por acesso negado. A lista mostra até 100 exemplos."
            ).secondaryText()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.status.issues.enumerated()), id: \.offset) { _, issue in
                        Text(issue).font(.system(size: 12)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if model.status.denied > 0 {
                DisclosureGroup("Como liberar acesso, se desejar", isExpanded: $guide) {
                    VStack(alignment: .leading, spacing: 10) {
                        Note(
                            "Em Privacidade e Segurança, confira Arquivos e Pastas. Para locais protegidos, Acesso Total ao Disco é opcional e dá ao Brisa leitura ampla. Reabra o app e analise novamente. Certos locais continuarão protegidos."
                        )
                        HStack {
                            Button("Arquivos e Pastas") { PrivacyPane.files.open() }
                            Button("Acesso Total ao Disco") { PrivacyPane.disk.open() }
                        }.buttonStyle(ActionStyle())
                    }.padding(.top, 8)
                }
            }
            Button("Fechar") { issues = false }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
        }.frame(width: 560, height: 440).padding(28).background(Ink.background).foregroundStyle(Ink.text)
    }
}
