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
    @Environment(\.still) private var still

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
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Cleanup") {
                if model.canReview && model.report.isEmpty { toolbar }
            }
            if model.cleaning {
                MoveProgress().entrance()
            } else if !model.report.isEmpty {
                CleanupReport()
            } else if model.canReview {
                warnings
                GeometryReader { geo in
                    let wide = geo.size.width >= 940
                    HStack(alignment: .top, spacing: wide ? 24 : 16) {
                        filters.frame(width: wide ? 210 : 186).entrance(1)
                        results.frame(maxWidth: .infinity, maxHeight: .infinity).entrance(2)
                        detail.frame(width: wide ? 256 : 210).frame(maxHeight: .infinity).card().entrance(3)
                    }
                }
                footer.entrance(4)
            } else {
                blocked
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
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
                symbol: "magnifyingglass", title: "Scanning",
                text: "\(Fmt.items(model.status.visited)) so far. You can review when it ends.", tint: Ink.mint
            ) {
                Button("Follow") { router.go(.storage) }.buttonStyle(ActionStyle(primary: true))
            }
        } else if model.status.cancelled {
            EmptyPane(symbol: "stop.circle", title: "Scan cancelled", text: "Finish a scan to choose what to clean.") {
                again
            }
        } else if let error = model.errorText {
            EmptyPane(
                symbol: "exclamationmark.triangle", title: "The scan did not finish", text: error, tint: Ink.coral
            ) {
                again
            }
        } else {
            EmptyPane(
                symbol: "internaldrive", title: "Start with a scan",
                text: "It finds caches, installers and large, old or empty items."
            ) {
                Button("Go to Storage") { router.go(.storage) }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("go-storage")
            }
        }
    }

    private var again: some View {
        HStack(spacing: 10) {
            Button("Scan again") {
                model.scan()
                router.go(.storage)
            }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("scan-again")
            Button("Choose folders") { router.go(.storage) }.buttonStyle(ActionStyle())
        }
    }

    @ViewBuilder private var warnings: some View {
        if let failure { Note(failure, symbol: "exclamationmark.triangle", tint: Ink.coral) }
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            if model.isStale(at: clock.date) {
                HStack(spacing: 10) {
                    Chip("Scanned at " + Fmt.time(model.status.finished), symbol: "clock", tint: Ink.gold)
                    Button("Scan again") {
                        model.scan()
                        router.go(.storage)
                    }.buttonStyle(ActionStyle(quiet: true)).disabled(!model.selected.isEmpty)
                }
            } else if model.status.skipped > 0 {
                Button {
                    router.go(.storage)
                } label: {
                    Chip(Fmt.count(model.status.skipped) + " places skipped", symbol: "exclamationmark.triangle", tint: Ink.gold)
                }.buttonStyle(.plain).help("See why in Storage")
            }
        }
    }

    // MARK: Toolbar and filters

    private var toolbar: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            if filtering || model.query.category != .all {
                Button("Clear filters") {
                    model.query.clearFilters()
                    router.search = ""
                }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("clear-filters")
            }
            SearchField(placeholder: "Search files")
            Button(activeFilters == 0 ? "Filters" : "Filters · \(activeFilters)") { showFilters.toggle() }
                .buttonStyle(ActionStyle()).accessibilityIdentifier("filters")
                .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                    options.padding(18).frame(width: 290).foregroundStyle(Ink.text).background(Ink.panel)
                }
            PillMenu(label: "Sort by", title: model.query.order.rawValue) {
                Picker("Sort by", selection: $model.query.order) {
                    ForEach(Query.Order.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
                }.pickerStyle(.inline)
            }.disabled(grouped)
        }.frame(height: 34)
    }

    private var filters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(BrisaCore.Category.allCases) { category in
                    CategoryRow(
                        category: category, tally: tallies[category], whole: tallies[.all]?.bytes ?? 0,
                        active: category == model.query.category
                    ) {
                        withAnimation(still ? nil : Motion.touch) {
                            model.query.category = category
                            model.query.origin = ""
                        }
                    }
                }
            }
        }.scrollIndicators(.never)
    }

    private var activeFilters: Int {
        [model.query.eligibleOnly, model.query.risk != nil, !model.query.location.isEmpty].count { $0 }
    }

    /// In its own panel: below the categories these controls stayed out of sight in smaller windows.
    private var options: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 10) {
            Toggle("Hide protected", isOn: $model.query.eligibleOnly).toggleStyle(MarkToggle())
                .onChange(of: model.query.eligibleOnly) { _, value in
                    if value && model.query.risk == .protected { model.query.risk = nil }
                }
            HStack {
                Text("Risk").secondaryText()
                Spacer()
                PillMenu(label: "Risk", title: model.query.risk?.label ?? "Any") {
                    Picker("Risk", selection: $model.query.risk) {
                        Text("Any").tag(nil as Risk?)
                        ForEach(Risk.allCases.filter { !model.query.eligibleOnly || $0 != .protected }, id: \.self) {
                            Text($0.label).tag(Optional($0))
                        }
                    }.pickerStyle(.inline)
                }
            }.padding(.top, 4)
            HStack {
                Text("Folder").secondaryText()
                Spacer()
                PillMenu(label: "Folder", title: placeName) {
                    Button("All") { model.query.location = "" }
                    ForEach(model.scope?.roots ?? [], id: \.self) { root in
                        Button(Fmt.path(root, home: model.home)) { model.query.location = root == "/" ? "" : root }
                    }
                }.help(model.query.location)
            }
            Stepper(value: $model.query.criteria.megabytes, in: 50...10000, step: 50) {
                limit("Large", "over \(Fmt.count(model.query.criteria.megabytes)) MB")
            }.padding(.top, 8)
            Stepper(value: $model.query.criteria.days, in: 30...3650, step: 30) {
                limit("Old", "over \(Fmt.count(model.query.criteria.days)) days")
            }
            Text("Age counts from the last change.").secondaryText(12).padding(.top, 4)
        }
    }

    private var placeName: String {
        let name = (model.query.location as NSString).lastPathComponent
        return name.isEmpty ? "All" : name.count > 18 ? String(name.prefix(17)) + "…" : name
    }
    private func limit(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).secondaryText()
            Spacer()
            Text(value).font(Face.text(13, .bold)).monospacedDigit()
        }
    }

    // MARK: Results

    private var results: some View {
        VStack(spacing: 8) {
            resultsHeader
            if loading && (grouped ? groups.isEmpty : page.items.isEmpty) {
                ProgressView("Loading…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if grouped ? groups.isEmpty : page.items.isEmpty {
                nothing
            } else {
                rows.opacity(loading ? 0.55 : 1)
            }
            // A single page needs no counter, the header already has it.
            if !grouped && page.count > PageBar.size {
                PageBar(offset: offset, count: page.count) { offset = $0 }
            }
        }
    }

    @ViewBuilder private var nothing: some View {
        if filtering {
            EmptyPane(
                symbol: "line.3.horizontal.decrease.circle", title: "Nothing matches", text: "What you selected before is still selected."
            ) {
                Button("Clear filters") {
                    model.query.clearFilters()
                    router.search = ""
                }.buttonStyle(ActionStyle())
            }
        } else {
            EmptyPane(
                symbol: "checkmark.circle", title: "All clear", text: "Nothing of this kind in the folders you scanned.",
                tint: Ink.mint)
        }
    }

    private var resultsHeader: some View {
        let category = model.query.category
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !model.query.origin.isEmpty {
                    Button {
                        model.query.origin = ""
                    } label: {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28).background(Ink.panel, in: Circle()).contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Back to all apps")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle).sectionTitle().lineLimit(1).truncationMode(.middle)
                    Text(headerDetail).secondaryText(12).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 4)
                if category == .cache && model.query.origin.isEmpty {
                    Segmented(
                        label: "Group cache", options: [(true, "Apps"), (false, "Files")],
                        selection: $cacheByApp)
                }
            }.frame(height: 36)
            HStack(spacing: 14) {
                if category.allowsBulkSelection {
                    Button(marking ? "Selecting…" : "Select all") {
                        let current = filter
                        marking = true
                        Task {
                            await model.markAll(current)
                            marking = false
                        }
                    }.disabled(marking || loading || eligibleCount == 0).accessibilityIdentifier("select-all")
                } else {
                    Button("Select this page") { model.select(page.items, true) }
                        .disabled(loading || !page.items.contains(where: \.canSelect))
                }
                if !grouped && page.items.contains(where: { model.selected[$0.id] != nil }) {
                    Button("Clear this page") { model.select(page.items, false) }
                }
                Spacer()
            }.buttonStyle(.plain).font(Face.text(13, .bold)).foregroundStyle(Ink.pink)
        }.padding(.horizontal, 10)
    }

    private var eligibleCount: Int {
        if grouped { return groups.reduce(0) { $0 + $1.tally.eligible } }
        if !model.query.origin.isEmpty { return page.count }
        return tallies[model.query.category]?.eligible ?? page.items.filter(\.canSelect).count
    }
    private var headerTitle: String {
        model.query.origin.isEmpty
            ? (model.query.category == .all ? "Everything" : model.query.category.rawValue)
            : AppInfo.find(model.query.origin).name
    }
    private var headerDetail: String {
        if grouped {
            let bytes = groups.reduce(Int64(0)) { $0 + $1.tally.bytes }
            let free = groups.reduce(Int64(0)) { $0 + $1.tally.eligibleBytes }
            return "\(Fmt.bytes(free)) of \(Fmt.bytes(bytes)) can go"
        }
        return "\(Fmt.items(page.count)) · \(Fmt.bytes(page.bytes))"
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if grouped {
                        ForEach(groups) { group in
                            GroupRow(group: group, focused: focusedGroup?.id == group.id, mark: toggle) {
                                focusedGroup = group
                                listFocused = true
                            } open: {
                                model.query.origin = group.origin
                            }.id(group.id)
                        }
                    } else {
                        ForEach(page.items) { item in
                            CandidateRow(item: item, focused: focusedItem?.id == item.id) {
                                focusedItem = item
                                listFocused = true
                            }.id(item.id)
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
                    Text("Choose an item").secondaryText()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }.scrollIndicators(.never)
    }

    @ViewBuilder private func itemDetail(_ item: Entry) -> some View {
        Image(systemName: Fmt.icon(item)).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.muted)
            .frame(height: 34).accessibilityHidden(true)
        name(item.name)
        risk(item.shownRisk, item.impact)
        VStack(spacing: 9) {
            fact("Size", (item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes))
            fact("Changed", Fmt.date(item.date))
            fact("Found as", item.reasons(model.query.criteria).map(\.rawValue).joined(separator: ", "))
        }.padding(.vertical, 4)
        place(item.path)
    }

    @ViewBuilder private func groupDetail(_ group: CacheGroup) -> some View {
        let info = AppInfo.find(group.origin)
        let path = (model.scope?.caches ?? "") + "/" + group.origin
        let locked = group.tally.eligible == 0
        AppIcon(info: info, size: 44)
        name(info.name)
        risk(
            locked ? .protected : .moderate,
            locked ? "The app is open, belongs to macOS or is unknown." : "The app may download this again. Quit it first.")
        VStack(spacing: 9) {
            fact("Size", Fmt.bytes(group.tally.bytes))
            fact("Can go", Fmt.bytes(group.tally.eligibleBytes))
            fact("Files", Fmt.count(group.tally.count))
        }.padding(.vertical, 4)
        Button("See files") { model.query.origin = group.origin }.buttonStyle(ActionStyle())
        place(path)
    }

    /// The level in blocks, its name and one sentence. Color is never the only sign.
    private func risk(_ risk: Risk, _ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: risk.symbol).font(.system(size: 12, weight: .semibold))
                Text(risk.label).font(Face.text(13, .bold))
                Spacer(minLength: 0)
            }.foregroundStyle(risk.color)
            Meter(level: risk == .high ? 3 : risk == .moderate ? 2 : 0, of: 3, color: risk.color)
            Text(reason).secondaryText(13).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    private func name(_ text: String) -> some View {
        // Identifiers have no spaces. They may break after a dot, never in the middle of a word.
        Text(text.contains(" ") ? text : text.replacingOccurrences(of: ".", with: ".\u{200B}"))
            .font(Face.display(18)).fixedSize(horizontal: false, vertical: true).accessibilityLabel(text)
    }
    /// The path is also the way to the Finder.
    private func place(_ path: String) -> some View {
        Button {
            reveal(path)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "folder").font(.system(size: 11))
                Text(Fmt.path(path, home: model.home)).font(Face.text(12)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(Ink.muted).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show in Finder: " + path).accessibilityLabel("Show in Finder, " + path)
    }
    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).secondaryText(12)
            Spacer(minLength: 8)
            Text(value).font(Face.text(13, .bold)).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Grows out of a hint as soon as something is selected.
    private var footer: some View {
        let count = model.selected.count
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(Ink.track)
                Circle().fill(Ink.pink).scaleEffect(count == 0 ? 0.2 : 1).opacity(count == 0 ? 0 : 1)
                Image(systemName: "hand.tap").foregroundStyle(Ink.muted).opacity(count == 0 ? 1 : 0)
                CheckLine().trim(from: 0, to: count == 0 ? 0 : 1)
                    .stroke(Ink.background, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(11)
            }.frame(width: 36, height: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(count == 0 ? "Nothing selected" : "\(Fmt.count(count)) selected · \(Fmt.bytes(model.selectedBytes))")
                    .font(count == 0 ? Face.text(14, .medium) : Face.display(20)).monospacedDigit()
                    .foregroundStyle(count == 0 ? Ink.muted : Ink.text)
                    .accessibilityIdentifier("selection-summary")
                if let notice = model.notice { Text(notice).font(Face.text(12)).foregroundStyle(Ink.gold) }
            }.lineLimit(1).steady()
            Spacer()
            if count > 0 {
                Button("Clear") { model.unmarkAll() }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityIdentifier("clear-selection").transition(.opacity)
            }
            Button("Review cleanup") { modal = model.review() }.buttonStyle(ActionStyle(primary: true))
                .disabled(count == 0 || marking).accessibilityIdentifier("review-selection")
        }.padding(.horizontal, 14).frame(height: 64).card(32)
            .animation(still ? nil : Motion.touch, value: count == 0)
    }
}

private struct CategoryRow: View {
    let category: BrisaCore.Category
    let tally: Tally?
    /// Size of all the categories together. The line under each name is its share.
    let whole: Int64
    let active: Bool
    let choose: () -> Void
    private var empty: Bool { tally?.count == 0 }
    /// Empty items have no size to show.
    private func weight(_ tally: Tally) -> String {
        category == .empty ? Fmt.items(tally.count) : Fmt.bytes(tally.bytes)
    }
    private var share: Double {
        guard let tally, whole > 0, category != .empty else { return 0 }
        return Double(tally.bytes) / Double(whole)
    }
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
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 18)
                    .foregroundStyle(active ? Ink.pink : Ink.muted)
                Text(category.rawValue).font(Face.text(14, active ? .bold : .medium)).steady()
                    .foregroundStyle(empty ? Ink.muted : Ink.text)
                Spacer(minLength: 4)
                if !empty { Text(tally.map(weight) ?? "").secondaryText(12).monospacedDigit() }
            }.lineLimit(1).padding(.horizontal, 10).frame(height: 34)
                .rowSurface(active: active, share: share, color: active ? Ink.pink : Ink.muted)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(
                category.rawValue + (tally.map { ", \(Fmt.items($0.count)), \(Fmt.bytes($0.bytes))" } ?? ""))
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
                label: "Select cache of " + info.name,
                value: marked == 0 ? .off : marked >= group.tally.eligible ? .on : .mixed
            ) { mark(group) }.disabled(group.tally.eligible == 0)
            Button(action: choose) {
                HStack(spacing: 12) {
                    AppIcon(info: info, size: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text(marked > 0 ? "\(Fmt.count(marked)) selected" : Fmt.items(group.tally.count))
                            .secondaryText(12).monospacedDigit()
                    }
                    Spacer(minLength: 2)
                    if group.tally.eligible == 0 { Image(systemName: "lock.fill").foregroundStyle(Ink.muted) }
                    Text(Fmt.bytes(group.tally.bytes)).font(Face.text(13, .bold)).monospacedDigit().fixedSize()
                }.frame(height: 52).contentShape(Rectangle())
            }.buttonStyle(.plain).help(group.origin)
            Button(action: open) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
                    .frame(width: 26, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("See files of " + info.name)
        }.padding(.horizontal, 6).rowSurface(active: focused)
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
            Mark(label: "Select " + item.name, value: marked ? .on : .off) {
                model.select(item, !marked)
                choose()
            }.disabled(!item.canSelect)
            Button(action: choose) {
                HStack(spacing: 12) {
                    Image(systemName: Fmt.icon(item)).font(.system(size: 18)).frame(width: 24)
                        .foregroundStyle(Ink.muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text(Fmt.path((item.path as NSString).deletingLastPathComponent, home: model.home)).secondaryText(11)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    if item.canSelect {
                        if item.risk == .high {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11))
                                .foregroundStyle(Ink.coral).help(item.impact).accessibilityLabel("High risk")
                        }
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Ink.muted)
                            .help(item.impact).accessibilityLabel("Protected")
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes)).font(Face.text(13, .bold))
                            .monospacedDigit()
                        Text(Fmt.date(item.date)).secondaryText(12)
                    }.fixedSize().frame(minWidth: 104, alignment: .trailing)
                }.frame(height: 52).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path)
        }.padding(.leading, 6).padding(.trailing, 12).rowSurface(active: focused)
    }
}

/// The items leave as small leaves, carried to the Trash in the center.
private struct MoveProgress: View {
    @Environment(LibraryModel.self) private var model
    var body: some View {
        let fraction = Double(model.moveDone) / Double(max(1, model.moveTotal))
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindProgress(fraction: fraction, symbol: "trash.fill").frame(width: 320, height: 182)
            RollingFigure(Fmt.percent(100 * fraction), size: 54).padding(.top, 22)
            Text("\(Fmt.count(model.moveDone)) of \(Fmt.items(model.moveTotal))").secondaryText(15).monospacedDigit()
            Text(model.moveName.isEmpty ? " " : model.moveName).secondaryText(12).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 440).padding(.top, 12)
            HStack(spacing: 8) {
                Button(model.stopping ? "Stopping…" : "Stop") { model.stopCleaning() }
                    .buttonStyle(ActionStyle()).disabled(model.stopping)
                InfoTip("Each item is checked again before it goes. What already went stays in the Trash.")
            }.padding(.top, 24)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
