import BrisaCore
import SwiftUI

struct CleanupView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @State private var page = Page()
    @State private var offset = 0
    @State private var selectedRow: Entry?
    @State private var modal: Review?
    @State private var loading = true
    @State private var failure: String?

    private struct Request: Equatable {
        let filter: Query
        let offset: Int
        let session: UUID
    }
    private var request: Request {
        var query = model.query
        query.text = router.search
        return Request(filter: query, offset: offset, session: model.scanID)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Revisar arquivos").pageTitle()
                Spacer()
                if model.canReview { toolbar }
            }
            if model.cleaning {
                ProgressView("Revalidando e movendo os itens…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.report.isEmpty {
                CleanupReport()
            } else if model.canReview {
                if model.status.skipped > 0 {
                    Note(
                        "Cobertura parcial. Os locais inacessíveis estão fora da seleção. Consulte as ocorrências em Armazenamento.",
                        tint: Ink.coral)
                }
                if let failure { Note(failure, tint: Ink.coral) }
                HStack(alignment: .top, spacing: 14) {
                    filters.frame(width: 174)
                    results.frame(maxWidth: .infinity).card()
                    detail.frame(width: 215).card()
                }
                footer
            } else {
                ContentUnavailableView {
                    Label(
                        model.busy
                            ? "Análise em andamento"
                            : model.status.cancelled ? "Análise cancelada" : "Comece analisando o disco",
                        systemImage: "externaldrive.badge.magnifyingglass")
                } description: {
                    Text(
                        "É preciso concluir uma análise para selecionar itens. Nenhum arquivo será movido durante a análise."
                    )
                } actions: {
                    Button("Ir para Armazenamento") { router.go(.storage) }.buttonStyle(ActionStyle(primary: true))
                }
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .sheet(item: $modal) { review in
            ReviewSheet(review: review) { apps in
                modal = nil
                model.clean(review, appsConfirmed: apps, monitor: monitor)
            }
        }
        .onChange(of: request.filter) { _, _ in
            offset = 0
            selectedRow = nil
        }
        .task(id: model.canReview ? request : nil) {
            guard model.canReview, let index = model.db else { return }
            let snapshot = request
            loading = true
            failure = nil
            do {
                try await Task.sleep(for: .milliseconds(170))
                let new = try await index.candidates(snapshot.filter, offset: snapshot.offset)
                guard !Task.isCancelled && model.db === index else { return }
                page = new
                selectedRow = new.items.first
                loading = false
            } catch {
                if !Task.isCancelled {
                    failure = error.localizedDescription
                    page = Page()
                    loading = false
                }
            }
        }
    }

    private var toolbar: some View {
        @Bindable var model = model
        return HStack {
            Picker("Ordenar por", selection: $model.query.order) {
                ForEach(Query.Order.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
            }.frame(width: 200)
            Button("Limpar filtros") {
                model.query = Query()
                router.search = ""
            }
            .buttonStyle(ActionStyle())
        }
    }

    private var filters: some View {
        @Bindable var model = model
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Categorias").fontWeight(.semibold).padding(.bottom, 4)
                ForEach(Category.allCases) { category in
                    Button {
                        model.query.category = category
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: symbol(category)).frame(width: 18)
                            Text(category.rawValue)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(9)
                            .foregroundStyle(category == model.query.category ? Ink.text : Ink.muted)
                            .background(
                                category == model.query.category ? Ink.raised : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Divider()
                Toggle("Só revisáveis", isOn: $model.query.eligibleOnly).toggleStyle(.checkbox)
                    .onChange(of: model.query.eligibleOnly) { _, value in
                        if value && model.query.risk == .protected { model.query.risk = nil }
                    }
                Text("Risco").fontWeight(.semibold)
                Picker("Risco", selection: $model.query.risk) {
                    Text("Qualquer risco").tag(nil as Risk?)
                    ForEach(Risk.allCases.filter { !model.query.eligibleOnly || $0 != .protected }, id: \.self) {
                        risk in Text(risk.label).tag(Optional(risk))
                    }
                }.labelsHidden().frame(maxWidth: .infinity)
                Text("Local").fontWeight(.semibold)
                Menu(
                    model.query.location.isEmpty
                        ? "Todo o escopo" : (model.query.location as NSString).lastPathComponent
                ) {
                    Button("Todo o escopo") { model.query.location = "" }
                    ForEach(model.scope?.roots ?? [], id: \.self) { root in
                        Button(root) { model.query.location = root == "/" ? "" : root }
                    }
                }.lineLimit(1).help(model.query.location)
                Divider()
                Text("Limites das categorias").fontWeight(.semibold)
                Stepper(
                    "Grandes · \(model.query.criteria.megabytes) MB", value: $model.query.criteria.megabytes,
                    in: 50...10000, step: 50
                ).font(.callout)
                Stepper(
                    "Antigos · \(model.query.criteria.days) dias", value: $model.query.criteria.days,
                    in: 30...3650, step: 30
                ).font(.callout)
                Text("A idade usa a última modificação. Tamanho e idade não indicam desuso.").secondaryText(12)
            }.padding(.trailing, 4)
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Fmt.bytes(page.bytes)).fontWeight(.semibold).monospacedDigit()
                Spacer()
                Button("Marcar elegíveis da página") {
                    for item in page.items where item.canSelect { model.select(item, true) }
                }.disabled(loading || !page.items.contains(where: \.canSelect)).font(.callout)
            }.padding(12)
            Divider()
            if loading {
                Spacer()
                ProgressView()
                Spacer()
            } else if page.items.isEmpty {
                ContentUnavailableView(
                    "Nada encontrado", systemImage: "magnifyingglass",
                    description: Text("Tente outro filtro ou analise mais pastas."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(page.items) { item in
                            CandidateRow(item: item, focused: selectedRow?.id == item.id) { selectedRow = item }
                            Divider()
                        }
                    }
                }.id(offset)
            }
            PageBar(offset: offset, count: page.count) { offset = $0 }
        }
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let item = selectedRow {
                    TileIcon(symbol: Fmt.icon(item))
                    Text(item.name).font(.headline).textSelection(.enabled)
                    Text(item.path).secondaryText(12).textSelection(.enabled).fixedSize(
                        horizontal: false, vertical: true)
                    Button("Mostrar no Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                    }.buttonStyle(ActionStyle())
                    Divider()
                    Text("\(item.type) · \(Fmt.bytes(item.bytes))").fontWeight(.medium)
                    Text("Modificado em " + Fmt.date(item.date)).secondaryText(12)
                    Text(item.reasons(model.query.criteria).map(\.rawValue).joined(separator: " · "))
                        .foregroundStyle(Ink.violet)
                    Label(item.risk.label, systemImage: item.canSelect ? "exclamationmark.triangle" : "lock")
                        .foregroundStyle(item.canSelect ? Ink.coral : Ink.muted)
                    Text(item.impact).secondaryText()
                } else {
                    Text("Selecione uma linha para ver os detalhes.").secondaryText()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(model.selected.count) selecionados · \(Fmt.bytes(model.selectedBytes))").fontWeight(
                    .semibold)
                Text("Inclui marcações fora dos filtros atuais.").secondaryText(12)
            }
            Spacer()
            Button("Desmarcar tudo") { model.selected = [:] }.buttonStyle(ActionStyle()).disabled(
                model.selected.isEmpty)
            Button("Revisar limpeza") { modal = model.review() }.buttonStyle(ActionStyle(primary: true))
                .disabled(model.selected.isEmpty || loading)
        }.padding(14).card()
    }
    private func symbol(_ category: Category) -> String {
        switch category {
        case .all: "square.grid.2x2"
        case .cache: "archivebox"
        case .empty: "folder"
        case .old: "clock"
        case .large: "externaldrive"
        case .installer: "shippingbox"
        case .apps: "app.dashed"
        }
    }
}

private struct CandidateRow: View {
    @Environment(LibraryModel.self) private var model
    let item: Entry
    let focused: Bool
    let choose: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Toggle(
                "Selecionar " + item.name,
                isOn: Binding(
                    get: { model.selected[item.id] != nil },
                    set: {
                        model.select(item, $0)
                        choose()
                    }
                )
            ).labelsHidden().toggleStyle(.checkbox).disabled(!item.canSelect)
            Button(action: choose) {
                HStack(spacing: 12) {
                    Image(systemName: Fmt.icon(item)).font(.title2).frame(width: 24)
                        .foregroundStyle(item.canSelect ? Ink.violet : Ink.muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text((item.path as NSString).deletingLastPathComponent).secondaryText(11)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    if !item.canSelect { Image(systemName: "lock").help(item.impact) }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes)).monospacedDigit()
                        Text(Fmt.date(item.date)).secondaryText(11)
                    }.fixedSize()
                }.frame(height: 62).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path)
        }.padding(.horizontal, 12).background(focused ? Ink.raised.opacity(0.65) : Color.clear)
    }
}
