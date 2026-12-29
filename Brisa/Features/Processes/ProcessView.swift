import BrisaCore
import SwiftUI

struct ProcessView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(Router.self) private var router
    @State private var group = "Todos"
    @State private var target: ProcessRow?
    @State private var key: ProcessRow.Key?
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
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Memória e processos").pageTitle()
                Spacer()
                Picker("Grupo", selection: $group) {
                    ForEach(["Todos", "Aplicativos", "Segundo plano", "Sistema / outros"], id: \.self) { Text($0) }
                }.frame(width: 200)
                Picker("Ordenar", selection: $router.processByCPU) {
                    Text("RAM").tag(false)
                    Text("CPU").tag(true)
                }.pickerStyle(.segmented).frame(width: 130)
            }
            HStack {
                Stat(title: "CPU geral", value: monitor.reading?.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral)
                Stat(title: "RAM estimada", value: monitor.reading?.ram.map(Fmt.bytes) ?? "—", tint: Ink.violet)
                Stat(
                    title: "Pressão de memória", value: monitor.pressure ?? "Indisponível",
                    tint: monitor.pressure == nil ? Ink.muted : monitor.pressure == "Normal" ? Ink.mint : Ink.coral
                )
                Button("Monitor de Atividade") {
                    NSWorkspace.shared.open(
                        URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }.buttonStyle(ActionStyle())
            }.padding(16).card()
            Note(
                "CPU por núcleo pode superar 100%. A RAM residente pode ser compartilhada. Destaque após três leituras acima de 70% de um núcleo ou ⅛ da RAM. Feche apenas apps que você reconhece."
            )
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Nome e PID")
                        Spacer()
                        Text("CPU").frame(width: 78, alignment: .trailing)
                        Text("Residente").frame(width: 100, alignment: .trailing)
                    }.secondaryText(12).padding(14)
                    Divider()
                    if rows.isEmpty {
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
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { row in
                                    Button {
                                        key = row.id
                                    } label: {
                                        HStack {
                                            Image(systemName: row.mayQuit ? "macwindow" : "gearshape")
                                                .foregroundStyle(row.consecutive >= 3 ? Ink.coral : Ink.muted)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(row.name).lineLimit(1).fontWeight(.medium)
                                                Text(
                                                    "PID \(row.id.pid)"
                                                        + (row.consecutive >= 3 ? " · Consumo alto" : "")
                                                ).secondaryText(11)
                                            }
                                            Spacer()
                                            Text(row.cpu.map(Fmt.percent) ?? "—").frame(
                                                width: 78, alignment: .trailing)
                                            Text(Fmt.bytes(row.bytes)).frame(width: 100, alignment: .trailing)
                                        }.monospacedDigit().padding(.horizontal, 14).frame(height: 54)
                                            .background(key == row.id ? Ink.raised : Color.clear).contentShape(
                                                Rectangle())
                                    }.buttonStyle(.plain)
                                    Divider()
                                }
                            }
                        }
                    }
                }.card()
                detail(rows.first { $0.id == key }).frame(width: 245)
            }
            if let message = monitor.message {
                Note(message)
            } else {
                Text(
                    "\(Fmt.count(rows.count)) visíveis · \(Fmt.count(monitor.unavailable)) inacessíveis ou já encerrados · Grupos estimados a partir da sessão e dos apps visíveis."
                ).secondaryText(12)
            }
        }.padding(.horizontal, 24).padding(.bottom, 22)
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

    @ViewBuilder private func detail(_ row: ProcessRow?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let row {
                    TileIcon(symbol: "cpu")
                    Text(row.name).sectionTitle()
                    Text(row.group).secondaryText()
                    Text("PID " + String(row.id.pid)).textSelection(.enabled)
                    HStack {
                        Stat(title: "CPU", value: row.cpu.map(Fmt.percent) ?? "—", tint: Ink.coral)
                        Stat(title: "Residente", value: Fmt.bytes(row.bytes), tint: Ink.violet)
                    }
                    if row.consecutive >= 3 { Note("Consumo elevado em leituras consecutivas.", tint: Ink.coral) }
                    if row.mayQuit {
                        Button("Mostrar aplicativo") { _ = monitor.application(row)?.activate(options: []) }
                            .buttonStyle(ActionStyle())
                        Button("Pedir encerramento…") { target = row }.buttonStyle(ActionStyle(primary: true))
                    } else {
                        Note(
                            "Somente leitura. O Brisa protege processos do sistema, serviços e apps sem identificação segura."
                        )
                    }
                } else {
                    Text("Investigar consumo").sectionTitle()
                    Note(
                        key == nil
                            ? "Escolha um processo na lista para ver detalhes e ações disponíveis."
                            : "O processo foi encerrado ou saiu deste filtro.")
                    Text("Priorize a pressão de memória. RAM ocupada, sozinha, não indica um problema.")
                        .secondaryText()
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.card()
    }
}
