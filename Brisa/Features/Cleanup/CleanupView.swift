import BrisaCore
import SwiftUI

struct CleanupView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @State private var page = Page()
    @State private var groups = [CacheGroup]()
    @State private var tallies = [BrisaCore.Category: Tally]()
    @State private var offset = 0
    @State private var focusedItem: Entry?
    @State private var focusedGroup: CacheGroup?
    @State private var cacheByApp = true
    @State private var modal: Review?
    @State private var loading = true
    @State private var marking = false
    @State private var showFilters = false
    @State private var failure: String?
    @FocusState private var listFocused: Bool

    private struct Request: Equatable {
        let filter: Query
        let offset: Int
        let grouped: Bool
        let session: UUID
    }
    private var filter: Query {
        var query = model.query
        query.text = router.search
        return query
    }
    /// Cache is reviewed by app first. Thousands of files with opaque names say little on their own.
    private var grouped: Bool { model.query.category == .cache && cacheByApp && model.query.origin.isEmpty }
    private var request: Request {
        Request(filter: filter, offset: offset, grouped: grouped, session: model.scanID)
    }
    private var filtering: Bool {
        !router.search.isEmpty || model.query.eligibleOnly || model.query.risk != nil || !model.query.location.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(model.report.isEmpty ? "Revisar arquivos" : "Resultado da limpeza").pageTitle()
                Spacer()
                if model.canReview && model.report.isEmpty { toolbar }
            }
            if model.cleaning {
                MoveProgress()
            } else if !model.report.isEmpty {
                CleanupReport()
            } else if model.canReview {
                warnings
                GeometryReader { geo in
                    let wide = geo.size.width >= 940
                    HStack(alignment: .top, spacing: 14) {
                        filters.frame(width: wide ? 214 : 190)
                        results.frame(maxWidth: .infinity, maxHeight: .infinity).card()
                        detail.frame(width: wide ? 250 : 205).frame(maxHeight: .infinity).card()
                    }
                }
                footer
            } else {
                blocked
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .sheet(item: $modal) { review in
            ReviewSheet(review: review) { reviewed, apps in
                modal = nil
                model.clean(reviewed, appsConfirmed: apps, monitor: monitor)
            }
        }
        .onChange(of: request.filter) { _, _ in
            offset = 0
            focusedItem = nil
            focusedGroup = nil
        }
        .task(id: model.canReview ? request : nil) { await load() }
    }

    private func load() async {
        guard model.canReview, let index = model.db else { return }
        let snapshot = request
        loading = true
        failure = nil
        do {
            try await Task.sleep(for: .milliseconds(150))
            if snapshot.grouped {
                let list = try await index.cacheGroups(snapshot.filter)
                guard !Task.isCancelled && model.db === index else { return }
                groups = list
                focusedGroup = list.first { $0.id == focusedGroup?.id } ?? list.first
            } else {
                let new = try await index.candidates(snapshot.filter, offset: snapshot.offset)
                guard !Task.isCancelled && model.db === index else { return }
                page = new
                focusedItem = new.items.first { $0.id == focusedItem?.id } ?? new.items.first
            }
            loading = false
            var wider = snapshot.filter
            wider.origin = ""
            let totals = try await index.summary(wider)
            guard !Task.isCancelled && model.db === index else { return }
            tallies = totals
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
            page = Page()
            groups = []
            loading = false
        }
    }

    // MARK: States

    @ViewBuilder private var blocked: some View {
        if model.busy {
            EmptyPane(
                symbol: "internaldrive", title: "Análise em andamento",
                text: "\(Fmt.items(model.status.visited)) examinados até agora. A revisão abre quando a análise terminar.",
                tint: Ink.mint
            ) {
                Button("Acompanhar análise") { router.go(.storage) }.buttonStyle(ActionStyle(primary: true))
            }
        } else if model.status.cancelled {
            EmptyPane(
                symbol: "stop.circle", title: "Análise cancelada",
                text: "O resultado parcial serve só para consulta. Conclua uma análise para selecionar itens."
            ) {
                again
            }
        } else if let error = model.errorText {
            EmptyPane(
                symbol: "exclamationmark.triangle", title: "A análise não foi concluída", text: error, tint: Ink.coral
            ) {
                again
            }
        } else {
            EmptyPane(
                symbol: "internaldrive", title: "Comece analisando o disco",
                text: "A análise encontra caches, instaladores, itens vazios, grandes e antigos. Nenhum arquivo é movido até você revisar e confirmar."
            ) {
                Button("Ir para Armazenamento") { router.go(.storage) }.buttonStyle(ActionStyle(primary: true))
            }
        }
    }

    private var again: some View {
        HStack(spacing: 10) {
            Button("Analisar novamente") {
                model.scan()
                router.go(.storage)
            }.buttonStyle(ActionStyle(primary: true))
            Button("Escolher locais") { router.go(.storage) }.buttonStyle(ActionStyle())
        }
    }

    @ViewBuilder private var warnings: some View {
        if let failure { Note(failure, symbol: "exclamationmark.triangle", tint: Ink.coral) }
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            if model.isStale(at: clock.date) {
                HStack {
                    Note("Análise feita às \(Fmt.time(model.status.finished)). O disco pode ter mudado.", symbol: "clock")
                    Button("Analisar novamente") {
                        model.scan()
                        router.go(.storage)
                    }.buttonStyle(ActionStyle()).disabled(!model.selected.isEmpty)
                }
            } else if model.status.skipped > 0 {
                Note(
                    "Cobertura parcial: \(Fmt.items(model.status.skipped)) fora da leitura. Veja os motivos em Armazenamento.",
                    tint: Ink.gold)
            }
        }
    }

    // MARK: Toolbar and filters

    private var toolbar: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            if filtering || model.query.category != .all {
                Button("Limpar filtros") {
                    model.query.clearFilters()
                    router.search = ""
                }.buttonStyle(ActionStyle())
            }
            Button(activeFilters == 0 ? "Filtros" : "Filtros · \(activeFilters)") { showFilters.toggle() }
                .buttonStyle(ActionStyle()).accessibilityIdentifier("filters")
                .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                    options.padding(18).frame(width: 270).foregroundStyle(Ink.text).background(Ink.panel)
                }
            Picker("Ordenar por", selection: $model.query.order) {
                ForEach(Query.Order.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
            }.frame(width: 200).disabled(grouped)
        }.frame(height: 34)
    }

    private var filters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(BrisaCore.Category.allCases) { category in
                    CategoryRow(
                        category: category, tally: tallies[category], active: category == model.query.category
                    ) {
                        model.query.category = category
                        model.query.origin = ""
                    }
                }
            }.padding(.trailing, 6)
        }.scrollIndicators(.never)
    }

    private var activeFilters: Int {
        [model.query.eligibleOnly, model.query.risk != nil, !model.query.location.isEmpty].count { $0 }
    }

    /// In its own panel: below the categories these controls stayed out of sight in smaller windows.
    private var options: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 10) {
            Toggle("Ocultar protegidos", isOn: $model.query.eligibleOnly).toggleStyle(.checkbox)
                .onChange(of: model.query.eligibleOnly) { _, value in
                    if value && model.query.risk == .protected { model.query.risk = nil }
                }
            Text("Risco").secondaryText(12)
            Picker("Risco", selection: $model.query.risk) {
                Text("Qualquer risco").tag(nil as Risk?)
                ForEach(Risk.allCases.filter { !model.query.eligibleOnly || $0 != .protected }, id: \.self) { risk in
                    Text(risk.label).tag(Optional(risk))
                }
            }.labelsHidden().frame(maxWidth: .infinity)
            Text("Local").secondaryText(12)
            Menu(
                model.query.location.isEmpty
                    ? "Todo o escopo" : (model.query.location as NSString).lastPathComponent
            ) {
                Button("Todo o escopo") { model.query.location = "" }
                ForEach(model.scope?.roots ?? [], id: \.self) { root in
                    Button(root) { model.query.location = root == "/" ? "" : root }
                }
            }.lineLimit(1).help(model.query.location)
            Divider().padding(.vertical, 4)
            Stepper(
                "Grandes: \(Fmt.count(model.query.criteria.megabytes)) MB ou mais",
                value: $model.query.criteria.megabytes, in: 50...10000, step: 50
            ).font(.system(size: 12))
            Stepper(
                "Antigos: \(Fmt.count(model.query.criteria.days)) dias ou mais", value: $model.query.criteria.days,
                in: 30...3650, step: 30
            ).font(.system(size: 12))
            Text("A idade usa a última modificação. Tamanho e idade não indicam desuso.").secondaryText(11)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Results

    private var results: some View {
        VStack(spacing: 0) {
            resultsHeader
            Divider()
            if loading && (grouped ? groups.isEmpty : page.items.isEmpty) {
                ProgressView("Carregando itens…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if grouped ? groups.isEmpty : page.items.isEmpty {
                nothing
            } else {
                rows.opacity(loading ? 0.55 : 1)
            }
            Divider()
            if grouped {
                HStack {
                    Text(groups.count == 1 ? "1 origem" : "\(Fmt.count(groups.count)) origens").secondaryText(12)
                    Spacer()
                }.padding(.horizontal, 12).frame(height: 40)
            } else {
                PageBar(offset: offset, count: page.count) { offset = $0 }
            }
        }
    }

    @ViewBuilder private var nothing: some View {
        if filtering {
            EmptyPane(
                symbol: "line.3.horizontal.decrease.circle", title: "Nenhum item com estes filtros",
                text: "As marcações feitas em outros filtros continuam na seleção."
            ) {
                Button("Limpar filtros") {
                    model.query.clearFilters()
                    router.search = ""
                }.buttonStyle(ActionStyle())
            }
        } else {
            EmptyPane(
                symbol: "checkmark.circle", title: "Nada nesta categoria",
                text: "A última análise não encontrou itens deste tipo nos locais escolhidos.", tint: Ink.mint)
        }
    }

    private var resultsHeader: some View {
        let category = model.query.category
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if !model.query.origin.isEmpty {
                    Button {
                        model.query.origin = ""
                    } label: {
                        Image(systemName: "chevron.left").frame(width: 22, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Voltar para todos os apps")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(headerDetail).secondaryText(12).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 4)
                if category == .cache && model.query.origin.isEmpty {
                    Picker("Agrupar cache", selection: $cacheByApp) {
                        Text("Por app").tag(true)
                        Text("Por arquivo").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            HStack(spacing: 14) {
                if category.allowsBulkSelection {
                    Button(marking ? "Marcando…" : "Marcar todos os elegíveis") {
                        let current = filter
                        marking = true
                        Task {
                            await model.markAll(current)
                            marking = false
                        }
                    }.disabled(marking || loading || eligibleCount == 0)
                } else {
                    Button("Marcar elegíveis da página") { model.select(page.items, true) }
                        .disabled(loading || !page.items.contains(where: \.canSelect))
                }
                if !grouped && page.items.contains(where: { model.selected[$0.id] != nil }) {
                    Button("Desmarcar página") { model.select(page.items, false) }
                }
                Spacer()
            }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.pink)
        }.padding(12)
    }

    private var eligibleCount: Int {
        if grouped { return groups.reduce(0) { $0 + $1.tally.eligible } }
        if !model.query.origin.isEmpty { return page.count }
        return tallies[model.query.category]?.eligible ?? page.items.filter(\.canSelect).count
    }
    private var headerTitle: String {
        model.query.origin.isEmpty
            ? (model.query.category == .all ? "Todas as categorias" : model.query.category.rawValue)
            : AppInfo.find(model.query.origin).name
    }
    private var headerDetail: String {
        if grouped {
            let bytes = groups.reduce(Int64(0)) { $0 + $1.tally.bytes }
            let free = groups.reduce(Int64(0)) { $0 + $1.tally.eligibleBytes }
            return "\(Fmt.bytes(bytes)) · \(Fmt.bytes(free)) podem ser revisados"
        }
        return "\(Fmt.items(page.count)) · \(Fmt.bytes(page.bytes))"
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if grouped {
                        ForEach(groups) { group in
                            GroupRow(group: group, focused: focusedGroup?.id == group.id, mark: toggle) {
                                focusedGroup = group
                                listFocused = true
                            } open: {
                                model.query.origin = group.origin
                            }.id(group.id)
                            Divider()
                        }
                    } else {
                        ForEach(page.items) { item in
                            CandidateRow(item: item, focused: focusedItem?.id == item.id) {
                                focusedItem = item
                                listFocused = true
                            }.id(item.id)
                            Divider()
                        }
                    }
                }
            }
            .id("\(offset)-\(grouped)-\(model.query.origin)")
            .focusable().focused($listFocused).focusEffectDisabled()
            .onMoveCommand { direction in move(direction, proxy) }
            .onKeyPress(.space) {
                if grouped {
                    guard let group = focusedGroup, group.tally.eligible > 0 else { return .ignored }
                    toggle(group)
                } else {
                    guard let item = focusedItem, item.canSelect else { return .ignored }
                    model.select(item, model.selected[item.id] == nil)
                }
                return .handled
            }
            .onKeyPress(.return) {
                guard grouped, let group = focusedGroup else { return .ignored }
                model.query.origin = group.origin
                return .handled
            }
        }
    }

    private func move(_ direction: MoveCommandDirection, _ proxy: ScrollViewProxy) {
        guard direction == .up || direction == .down else { return }
        let step = direction == .down ? 1 : -1
        if grouped {
            let position = groups.firstIndex { $0.id == focusedGroup?.id } ?? 0
            guard groups.indices.contains(position + step) else { return }
            focusedGroup = groups[position + step]
            proxy.scrollTo(groups[position + step].id)
        } else {
            let position = page.items.firstIndex { $0.id == focusedItem?.id } ?? 0
            guard page.items.indices.contains(position + step) else { return }
            focusedItem = page.items[position + step]
            proxy.scrollTo(page.items[position + step].id)
        }
    }

    private func toggle(_ group: CacheGroup) {
        if (model.markedOrigins[group.origin] ?? 0) >= group.tally.eligible {
            model.unmark(origin: group.origin)
        } else {
            var query = filter
            query.origin = group.origin
            Task { await model.markAll(query) }
        }
    }

    // MARK: Detail and footer

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if grouped, let group = focusedGroup {
                    groupDetail(group)
                } else if !grouped, let item = focusedItem {
                    itemDetail(item)
                } else {
                    Text("Escolha uma linha para ver os detalhes.").secondaryText()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
    }

    @ViewBuilder private func itemDetail(_ item: Entry) -> some View {
        HStack {
            TileIcon(symbol: Fmt.icon(item))
            Spacer()
            RiskBadge(item: item)
        }
        Text(item.name).font(.headline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Text(item.impact).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        Divider()
        fact("Tamanho", (item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes))
        fact("Tipo", item.type)
        fact("Modificado", Fmt.date(item.date))
        fact("Motivo", item.reasons(model.query.criteria).map(\.rawValue).joined(separator: ", "))
        Text(item.path).secondaryText(12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Button("Mostrar no Finder") { reveal(item.path) }.buttonStyle(ActionStyle())
    }

    @ViewBuilder private func groupDetail(_ group: CacheGroup) -> some View {
        let info = AppInfo.find(group.origin)
        let path = (model.scope?.caches ?? "") + "/" + group.origin
        AppIcon(info: info, size: 44)
        Text(info.name).font(.headline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Text(
            group.tally.eligible == 0
                ? "Protegido. O app está aberto, pertence ao macOS ou a origem não foi reconhecida."
                : "O app pode recriar estes dados e precisar de novos downloads. Mantenha-o fechado durante a limpeza."
        ).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        Divider()
        fact("Total", Fmt.bytes(group.tally.bytes))
        fact("Revisável", Fmt.bytes(group.tally.eligibleBytes))
        fact("Arquivos", Fmt.count(group.tally.count))
        fact("Marcados", Fmt.count(model.markedOrigins[group.origin] ?? 0))
        Text(path).secondaryText(12).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Button("Ver arquivos") { model.query.origin = group.origin }.buttonStyle(ActionStyle())
        Button("Mostrar no Finder") { reveal(path) }.buttonStyle(ActionStyle())
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).secondaryText(12)
            Spacer(minLength: 8)
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private var footer: some View {
        let count = model.selected.count
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    count == 0
                        ? "Nada selecionado"
                        : "\(Fmt.count(count)) \(count == 1 ? "selecionado" : "selecionados") · \(Fmt.bytes(model.selectedBytes))"
                ).fontWeight(.semibold).monospacedDigit().accessibilityIdentifier("selection-summary")
                Text(
                    model.notice
                        ?? (count == 0
                            ? "Marque os itens que deseja revisar. Nada é marcado automaticamente."
                            : "A seleção reúne todas as categorias e páginas.")
                ).font(.system(size: 12)).foregroundStyle(model.notice == nil ? Ink.muted : Ink.gold)
            }
            Spacer()
            Button("Desmarcar tudo") { model.unmarkAll() }.buttonStyle(ActionStyle()).disabled(count == 0)
            Button("Revisar limpeza") { modal = model.review() }.buttonStyle(ActionStyle(primary: true))
                .disabled(count == 0 || marking).accessibilityIdentifier("review-selection")
        }.padding(14).card()
    }
}

private struct CategoryRow: View {
    let category: BrisaCore.Category
    let tally: Tally?
    let active: Bool
    let choose: () -> Void
    private var symbol: String {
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
    var body: some View {
        Button(action: choose) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(active ? Ink.pink : Ink.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.rawValue).font(.system(size: 13, weight: active ? .semibold : .regular))
                    Text(tally.map { "\(Fmt.items($0.count)) · \(Fmt.bytes($0.bytes))" } ?? "—")
                        .secondaryText(11).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 44)
                .background(active ? Ink.raised : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .combine)
            .accessibilityIdentifier("category-\(category)")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct GroupRow: View {
    @Environment(LibraryModel.self) private var model
    let group: CacheGroup
    let focused: Bool
    let mark: (CacheGroup) -> Void
    let choose: () -> Void
    let open: () -> Void
    var body: some View {
        let info = AppInfo.find(group.origin)
        let marked = model.markedOrigins[group.origin] ?? 0
        HStack(spacing: 8) {
            Mark(
                label: "Selecionar cache de " + info.name,
                value: marked == 0 ? .off : marked >= group.tally.eligible ? .on : .mixed
            ) { mark(group) }.disabled(group.tally.eligible == 0)
            Button(action: choose) {
                HStack(spacing: 12) {
                    AppIcon(info: info, size: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(marked > 0 ? "\(Fmt.count(marked)) marcados" : Fmt.items(group.tally.count))
                            .secondaryText(11).monospacedDigit()
                    }
                    Spacer(minLength: 2)
                    if group.tally.eligible == 0 { Image(systemName: "lock.fill").foregroundStyle(Ink.muted) }
                    Text(Fmt.bytes(group.tally.bytes)).monospacedDigit().fixedSize()
                }.frame(height: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).help(group.origin)
            Button(action: open) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
                    .frame(width: 26, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Ver arquivos de " + info.name)
        }.padding(.horizontal, 8).background(focused ? Ink.raised.opacity(0.65) : Color.clear)
    }
}

private struct CandidateRow: View {
    @Environment(LibraryModel.self) private var model
    let item: Entry
    let focused: Bool
    let choose: () -> Void
    var body: some View {
        let marked = model.selected[item.id] != nil
        HStack(spacing: 8) {
            Mark(label: "Selecionar " + item.name, value: marked ? .on : .off) {
                model.select(item, !marked)
                choose()
            }.disabled(!item.canSelect)
            Button(action: choose) {
                HStack(spacing: 12) {
                    Image(systemName: Fmt.icon(item)).font(.system(size: 18)).frame(width: 24)
                        .foregroundStyle(item.canSelect ? Ink.violet : Ink.muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text((item.path as NSString).deletingLastPathComponent).secondaryText(11)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    if item.canSelect {
                        if item.risk == .high {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                                .foregroundStyle(Ink.coral).help(item.impact).accessibilityLabel("Risco alto")
                        }
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Ink.muted)
                            .help(item.impact).accessibilityLabel("Protegido")
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes)).monospacedDigit()
                        Text(Fmt.date(item.date)).secondaryText(11)
                    }.fixedSize().frame(minWidth: 104, alignment: .trailing)
                }.frame(height: 56).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path)
        }.padding(.leading, 8).padding(.trailing, 12).background(focused ? Ink.raised.opacity(0.65) : Color.clear)
    }
}

private struct MoveProgress: View {
    @Environment(LibraryModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Enviando à Lixeira").sectionTitle()
            ProgressView(value: Double(model.moveDone), total: Double(max(1, model.moveTotal)))
                .progressViewStyle(.linear)
            HStack {
                Text("\(Fmt.count(model.moveDone)) de \(Fmt.items(model.moveTotal))").monospacedDigit()
                Spacer()
                Text(model.moveName).secondaryText().lineLimit(1).truncationMode(.middle)
            }
            Note("Cada item é conferido de novo antes de ser movido. Interromper mantém na Lixeira o que já foi enviado.")
            Button(model.stopping ? "Interrompendo…" : "Interromper") { model.stopCleaning() }
                .buttonStyle(ActionStyle()).disabled(model.stopping)
        }.padding(24).card().frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Name and icon of the app that owns a cache folder, when it is installed. Otherwise the folder name itself.
@MainActor struct AppInfo {
    let name: String
    let icon: NSImage?
    private static var known = [String: AppInfo]()
    static func find(_ identifier: String) -> AppInfo {
        if let info = known[identifier] { return info }
        var info = AppInfo(name: identifier, icon: nil)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            let name = FileManager.default.displayName(atPath: url.path)
            info = AppInfo(
                name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
                icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        known[identifier] = info
        return info
    }
}

struct AppIcon: View {
    let info: AppInfo
    let size: CGFloat
    var body: some View {
        if let icon = info.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            TileIcon(symbol: "archivebox", size: size)
        }
    }
}
