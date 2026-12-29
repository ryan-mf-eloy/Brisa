import BrisaCore
import SwiftUI

struct ProcessView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(Router.self) private var router
    @State private var group = "Todos"
    @State private var target: ProcessRow?
    @State private var key: ProcessRow.Key?
    @Environment(\.accessibilityReduceMotion) private var still
    private var filtered: [ProcessRow] {
        monitor.rows.filter { row in
            (group == "Todos" || group == row.group)
                && (router.search.isEmpty || row.name.localizedCaseInsensitiveContains(router.search)
                    || "\(row.id.pid)".contains(router.search))
        }.sorted { a, b in
            if router.processByCPU, (a.cpu ?? -1) != (b.cpu ?? -1) { return (a.cpu ?? -1) > (b.cpu ?? -1) }
            return a.bytes == b.bytes ? a.id.pid < b.id.pid : a.bytes > b.bytes
        }
    }
    var body: some View {
        @Bindable var router = router
        let rows = filtered
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Memória e processos") {
                SearchField(placeholder: "Buscar nome ou PID")
                PillMenu(label: "Grupo", title: group) {
                    Picker("Grupo", selection: $group) {
                        ForEach(["Todos", "Aplicativos", "Segundo plano", "Sistema / outros"], id: \.self) { Text($0) }
                    }.pickerStyle(.inline)
                }
                Segmented(
                    label: "Ordenar por", options: [(false, "Memória"), (true, "CPU")],
                    selection: $router.processByCPU)
            }
            HStack(spacing: 24) {
                Fact("CPU", monitor.reading?.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral)
                Fact("Memória", monitor.reading?.ram.map(Fmt.bytes) ?? "—", tint: Ink.violet)
                Fact(
                    "Pressão", monitor.pressure ?? "Indisponível",
                    tint: monitor.pressure == nil ? Ink.muted : monitor.pressure == "Normal" ? Ink.mint : Ink.gold)
                Fact("Visíveis", Fmt.count(rows.count))
                InfoTip(
                    "A CPU é medida por núcleo e pode superar 100%. A memória residente pode ser compartilhada entre processos. O destaque aparece após três leituras acima de 70% de um núcleo ou de ⅛ da RAM. \(Fmt.count(monitor.unavailable)) processos não puderam ser lidos ou já terminaram. Os grupos são estimados."
                )
                Spacer(minLength: 0)
                Button("Monitor de Atividade") {
                    NSWorkspace.shared.open(
                        URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }.buttonStyle(ActionStyle(quiet: true)).padding(.trailing, -10)
            }.frame(height: 28)
            if let message = monitor.message { Note(message, tint: Ink.mint) }
            HStack(alignment: .top, spacing: 24) {
                VStack(spacing: 4) {
                    HStack(spacing: 0) {
                        Text("Processo")
                        Spacer()
                        Text("CPU").frame(width: 78, alignment: .trailing)
                        Text("Residente").frame(width: 100, alignment: .trailing)
                    }.secondaryText(12).padding(.horizontal, 12)
                    if rows.isEmpty { nothing } else { list(rows) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if key != nil {
                    detail(rows.first { $0.id == key }).frame(width: 252).frame(maxHeight: .infinity).card()
                        .transition(.opacity)
                }
            }
        }.padding(.horizontal, 32).padding(.bottom, 24)
            .alert(
                "Pedir encerramento de \(target?.name ?? "")?",
                isPresented: Binding(
                    get: { target != nil }, set: { if !$0 { target = nil } }
                ), presenting: target
            ) { row in
                Button("Cancelar", role: .cancel) {}
                Button("Pedir encerramento") { Task { await monitor.quit(row) } }
            } message: { _ in
                Text(
                    "Salve seu trabalho antes de continuar. O aplicativo poderá solicitar confirmação ou recusar o pedido."
                )
            }
    }

    @ViewBuilder private var nothing: some View {
        if monitor.processesAt == nil {
            ProgressView("Lendo processos…").controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if monitor.rows.isEmpty {
            EmptyPane(
                symbol: "cpu", title: "Processos indisponíveis",
                text: "O macOS não informou os processos. Tente atualizar a leitura.", tint: Ink.coral)
        } else {
            EmptyPane(
                symbol: "magnifyingglass", title: "Nenhum processo encontrado",
                text: "Confira a busca e o grupo escolhido."
            ) {
                Button("Mostrar todos") {
                    group = "Todos"
                    router.search = ""
                }.buttonStyle(ActionStyle())
            }
        }
    }

    /// The line under each row compares it with the largest one, in the measure that orders the list.
    private func list(_ rows: [ProcessRow]) -> some View {
        let byCPU = router.processByCPU
        let top = byCPU ? max(1, rows.first?.cpu ?? 0) : Double(max(1, rows.first?.bytes ?? 0))
        return ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(rows) { row in
                    Button {
                        withAnimation(still ? nil : .smooth(duration: 0.2)) { key = key == row.id ? nil : row.id }
                    } label: {
                        HStack(spacing: 0) {
                            icon(row).frame(width: 24, height: 24).padding(.trailing, 11)
                            Text(row.name).lineLimit(1).fontWeight(.medium)
                            Text(String(row.id.pid)).secondaryText(11).padding(.leading, 8)
                            if row.consecutive >= 3 {
                                Label("Consumo alto", systemImage: "flame").font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Ink.gold).lineLimit(1).fixedSize().padding(.leading, 10)
                            }
                            Spacer(minLength: 8)
                            Text(row.cpu.map(Fmt.percent) ?? "—").frame(width: 78, alignment: .trailing)
                                .foregroundStyle(byCPU ? Ink.text : Ink.muted)
                            Text(Fmt.bytes(row.bytes)).frame(width: 100, alignment: .trailing)
                                .foregroundStyle(byCPU ? Ink.muted : Ink.text)
                        }.monospacedDigit().padding(.horizontal, 12).frame(height: 38)
                            .rowSurface(
                                active: key == row.id, share: (byCPU ? row.cpu ?? 0 : Double(row.bytes)) / top,
                                color: byCPU ? Ink.coral : Ink.violet
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func icon(_ row: ProcessRow) -> some View {
        if row.group == "Aplicativos", let identifier = row.appID, let image = AppInfo.find(identifier).icon {
            Image(nsImage: image).resizable().accessibilityHidden(true)
        } else {
            Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(Ink.muted)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func detail(_ row: ProcessRow?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    if let row { icon(row).frame(width: 36, height: 36) }
                    Spacer()
                    Button {
                        withAnimation(still ? nil : .smooth(duration: 0.2)) { key = nil }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.muted)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Fechar detalhes")
                }
                if let row {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).sectionTitle().fixedSize(horizontal: false, vertical: true)
                        Text(row.group + " · PID " + String(row.id.pid)).secondaryText(12).textSelection(.enabled)
                    }
                    Stat(title: "CPU", value: row.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral)
                    Stat(title: "Memória residente", value: Fmt.bytes(row.bytes), tint: Ink.violet)
                    if row.consecutive >= 3 {
                        Note("Consumo elevado em leituras seguidas.", symbol: "flame", tint: Ink.gold)
                    }
                    if row.mayQuit {
                        Text("Feche apenas apps que você reconhece.").secondaryText(12)
                        Button("Pedir encerramento…") { target = row }.buttonStyle(ActionStyle(primary: true))
                        Button("Mostrar aplicativo") { _ = monitor.application(row)?.activate(options: []) }
                            .buttonStyle(ActionStyle())
                    } else {
                        Note(
                            "Somente leitura. O Brisa protege processos do sistema, serviços e apps sem identificação segura.",
                            symbol: "lock")
                    }
                } else {
                    Text("O processo foi encerrado ou saiu deste filtro.").secondaryText()
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.never)
    }
}
