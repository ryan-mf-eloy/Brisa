import BrisaCore
import QuickLook
import SwiftUI

/// Everything about cleaning in one place: the search by name, what a scan says that can go, what may hurt and the last
/// check. The list of a scan is split by advice first, then by kind, so that nobody has to judge thousands of files one
/// by one. The field at the top always looks in the whole Mac, before and after a scan.
struct CleanupView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(Seeker.self) private var seeker
    @Environment(\.still) private var still
    /// The person is looking for something by its name, and the answer takes the place of the list.
    @State private var seeking = false
    /// Counts the times the person goes from the field to the results.
    @State private var entering = 0
    @State private var tiers = [Tier: [BrisaCore.Category: Tally]]()
    @State private var groups = [CacheGroup]()
    @State private var sections = [BrisaCore.Category: Page]()
    @State private var page = Page()
    @State private var offset = 0
    @State private var focusedItem: Entry?
    @State private var focusedGroup: CacheGroup?
    @State private var modal: Review?
    @State private var loading = true
    @State private var marking = false
    @State private var showFilters = false
    @State private var failure: String?
    @State private var preview: URL?
    @State private var askBin = false
    @FocusState private var listFocused: Bool

    /// Items of each kind shown before "See all".
    private static let short = 5

    /// Cache is shown by app, the other groups by kind. A long list only appears when the person opens one of them.
    private enum Layout { case apps, sections, list }
    private struct Request: Equatable {
        let filter: Query
        let offset: Int
        let layout: Layout
        let session: UUID
    }
    private var tier: Tier {
        model.query.tier
            ?? Tier.allCases.first { $0 != .protected && (model.tiers[$0]?[.all]?.count ?? 0) > 0 } ?? .recommended
    }
    private var layout: Layout {
        if !model.query.origin.isEmpty { return .list }
        if tier == .recommended { return .apps }
        return model.query.category == .all && tier != .protected ? .sections : .list
    }
    private var filter: Query {
        var query = model.query
        query.tier = tier
        if tier == .recommended { query.category = .cache }
        return query
    }
    private var request: Request {
        Request(filter: filter, offset: offset, layout: layout, session: model.scanID)
    }
    private var filtering: Bool { !model.query.location.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Cleanup") { if !model.cleaning { toolbar } }
            if model.cleaning {
                MoveProgress().entrance()
            } else if seeking {
                FindView(preview: $preview, entering: entering).frame(maxHeight: .infinity)
                if !seeker.isEmpty || !model.selected.isEmpty { footer }
            } else if !model.report.isEmpty {
                CleanupReport()
            } else if model.canReview {
                warnings
                advice.entrance(1)
                GeometryReader { geo in
                    HStack(alignment: .top, spacing: 20) {
                        results.frame(maxWidth: .infinity, maxHeight: .infinity).entrance(3)
                        detail.frame(width: geo.size.width >= 940 ? 270 : 226).frame(maxHeight: .infinity).card()
                            .entrance(4)
                    }
                }
                footer.entrance(5)
            } else if model.busy {
                ScanProgress().entrance()
            } else {
                start
                if !model.selected.isEmpty { footer.entrance() }
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 24)
        .sheet(item: $modal) { review in
            ReviewSheet(review: review) { reviewed, apps in
                modal = nil
                finish()
                model.clean(reviewed, appsConfirmed: apps, monitor: monitor)
            }
        }
        .quickLookPreview($preview)
        .onChange(of: router.search, initial: true) { _, text in
            if !text.isEmpty { seeking = true }
            seeker.wanted.text = text
        }
        .onDisappear { seeker.clear() }
        .onChange(of: request.filter) { _, _ in
            offset = 0
            focusedItem = nil
            focusedGroup = nil
        }
        .task(id: model.canReview ? request : nil) { await load() }
    }

    private func load() async {
        guard model.canReview, let index = model.db else { return }
        let now = request
        loading = true
        failure = nil
        func stale() -> Bool { Task.isCancelled || model.db !== index }
        do {
            try await Task.sleep(for: .milliseconds(120))
            switch now.layout {
            case .apps:
                let list = try await index.cacheGroups(now.filter)
                if stale() { return }
                groups = list
                focusedGroup = list.first { $0.id == focusedGroup?.id } ?? list.first
            case .sections:
                var parts = [BrisaCore.Category: Page]()
                for category in tier.categories {
                    var part = now.filter
                    part.category = category
                    parts[category] = try await index.candidates(part, limit: Self.short)
                }
                if stale() { return }
                sections = parts
                focusedItem = visible.first { $0.id == focusedItem?.id } ?? visible.first
            case .list:
                let new = try await index.candidates(now.filter, offset: now.offset)
                if stale() { return }
                page = new
                focusedItem = new.items.first { $0.id == focusedItem?.id } ?? new.items.first
            }
            loading = false
            let totals = try await index.tiers(now.filter)
            if stale() { return }
            tiers = totals
        } catch {
            if stale() { return }
            failure = error.localizedDescription
            page = Page()
            groups = []
            sections = [:]
            loading = false
        }
    }

    // MARK: Before the results

    @ViewBuilder private var start: some View {
        if model.status.cancelled {
            EmptyPane(
                symbol: "stop.circle", title: "Scan cancelled",
                text: "Finish a scan to see what can go, or look for a name above."
            ) {
                again
            }
        } else if let error = model.errorText {
            EmptyPane(
                symbol: "exclamationmark.triangle", title: "The scan did not finish", text: error, tint: Ink.coral
            ) {
                again
            }
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                WindRest(symbol: "sparkles", tint: Ink.pink).frame(width: 250, height: 126).entrance()
                Text("Find what can go").font(Face.display(34)).padding(.top, 26).entrance(1)
                Text(places).secondaryText(14).lineLimit(1).padding(.top, 4).entrance(1)
                HStack(spacing: 14) {
                    ForEach(Array([Tier.recommended, .check, .high].enumerated()), id: \.element) { index, tier in
                        VStack(spacing: 10) {
                            Image(systemName: tier.symbol).font(.system(size: 20, weight: .medium))
                                .foregroundStyle(tier.color).frame(width: 48, height: 48)
                                .background(Ink.track, in: Circle())
                            Text(tier.label).font(Face.display(16))
                            Text(tier.reason).secondaryText(12)
                        }.lineLimit(1).padding(.vertical, 20).frame(maxWidth: .infinity).card()
                            .accessibilityElement(children: .combine).entrance(index + 2)
                    }
                }.frame(maxWidth: 680).padding(.top, 30)
                HStack(spacing: 10) {
                    Button("Start scan") { model.scan() }.buttonStyle(ActionStyle(primary: true))
                        .disabled(!model.deep && model.chosen.isEmpty).accessibilityIdentifier("find-cleanup")
                    Button("Choose folders") { router.go(.storage) }.buttonStyle(ActionStyle())
                        .accessibilityIdentifier("go-storage")
                    // Nothing to offer when the Finder says that it is empty.
                    if model.bin != 0 {
                        Button(model.emptying ? "Emptying…" : "Empty Trash…") { askBin = true }
                            .buttonStyle(ActionStyle(quiet: true)).disabled(model.emptying)
                            .accessibilityIdentifier("empty-trash")
                    }
                    InfoTip(
                        "The scan only reads. Nothing comes selected, you check the list before anything moves, and what goes waits in the Trash."
                    )
                }.padding(.top, 28).entrance(5)
                if let text = model.emptyProblem ?? (model.emptied ? "The Trash is empty." : nil) {
                    Text(text).font(Face.text(12)).foregroundStyle(model.emptied ? Ink.mint : Ink.gold).padding(.top, 12)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(EmptyBinAlert(shown: $askBin)).task { await model.countBin() }
        }
    }

    /// Where the scan will look, as chosen in Storage.
    private var places: String {
        if model.deep { return "In the whole internal disk" }
        let names = model.chosen.sorted().map { ($0 as NSString).lastPathComponent }
        guard !names.isEmpty else { return "No folder chosen" }
        return "In " + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
    }

    private var again: some View {
        HStack(spacing: 10) {
            Button("Scan again") { model.scan() }.buttonStyle(ActionStyle(primary: true))
                .accessibilityIdentifier("scan-again")
            Button("Choose folders") { router.go(.storage) }.buttonStyle(ActionStyle())
        }
    }

    @ViewBuilder private var warnings: some View {
        if let failure { Note(failure, symbol: "exclamationmark.triangle", tint: Ink.coral) }
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            if model.isStale(at: clock.date) {
                HStack(spacing: 10) {
                    Chip("Scanned at " + Fmt.time(model.status.finished), symbol: "clock", tint: Ink.gold)
                    Button("Scan again") { model.scan() }.buttonStyle(ActionStyle(quiet: true))
                        .disabled(!model.selected.isEmpty)
                }
            }
        }
    }

    // MARK: Toolbar and advice

    /// One field for everything. The rest belongs to the list of the scan and leaves while the person looks for a name.
    private var toolbar: some View {
        @Bindable var model = model
        let listed = !seeking && model.canReview && model.report.isEmpty
        return HStack(spacing: 8) {
            SearchField(
                placeholder: "Search apps, files and folders", limit: .infinity,
                enter: {
                    seeking = true
                    seeker.prepare()
                },
                next: { entering += 1 }, leave: leave)
            if seeking {
                Button("Done") { finish() }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("end-search")
            }
            if listed {
                if filtering {
                    Button("Clear filters") { clear() }.buttonStyle(ActionStyle(quiet: true))
                        .accessibilityIdentifier("clear-filters")
                }
                Button(model.query.location.isEmpty ? "Filters" : "Filters · 1") { showFilters.toggle() }
                    .buttonStyle(ActionStyle()).accessibilityIdentifier("filters")
                    .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                        options.padding(18).frame(width: 290).foregroundStyle(Ink.text).background(Ink.panel)
                    }
                PillMenu(label: "Sort by", title: model.query.order.rawValue) {
                    Picker("Sort by", selection: $model.query.order) {
                        ForEach(Query.Order.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
                    }.pickerStyle(.inline)
                }.disabled(layout == .apps)
                AskButton(topic: .cleanup)
            }
        }.frame(height: 34)
    }

    /// The first time erases the words, and the second one goes back to the list.
    private func leave() {
        if seeker.remains != nil {
            seeker.closeTrace()
        } else if router.search.isEmpty && !seeker.wanted.filtered {
            finish()
        } else {
            router.search = ""
            seeker.clear()
        }
    }
    private func finish() {
        seeking = false
        router.search = ""
        seeker.clear()
        // The field gives the keyboard back, so that a click on it means a new search.
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func clear() { model.query.location = "" }

    private var advice: some View {
        let tiers = tiers.isEmpty ? model.tiers : tiers
        let whole = Tier.allCases.reduce(Int64(0)) { $0 + (tiers[$1]?[.all]?.bytes ?? 0) }
        return HStack(spacing: 14) {
            ForEach(Tier.allCases) { item in
                TierCard(tier: item, tally: tiers[item]?[.all], whole: whole, active: item == tier) {
                    withAnimation(still ? nil : Motion.touch) {
                        model.query.tier = item
                        model.query.category = .all
                        model.query.origin = ""
                    }
                }
            }
        }
    }

    private var options: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 10) {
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

    /// The items on screen, in order and once each, for the keyboard.
    private var visible: [Entry] {
        guard layout == .sections else { return page.items }
        var seen = Set<Int64>()
        return tier.categories.flatMap { sections[$0]?.items ?? [] }.filter { seen.insert($0.id).inserted }
    }
    private var empty: Bool { layout == .apps ? groups.isEmpty : visible.isEmpty }

    private var results: some View {
        VStack(spacing: 8) {
            if layout != .sections && !empty { header }
            if loading && empty {
                ProgressView("Loading…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if empty {
                nothing
            } else {
                rows.opacity(loading ? 0.55 : 1)
            }
            // A single page needs no counter, the header already has it.
            if layout == .list && page.count > PageBar.size {
                PageBar(offset: offset, count: page.count) { offset = $0 }
            }
        }
    }

    @ViewBuilder private var nothing: some View {
        if filtering {
            EmptyPane(
                symbol: "line.3.horizontal.decrease.circle", title: "Nothing matches",
                text: "What you selected before is still selected."
            ) {
                Button("Clear filters") { clear() }.buttonStyle(ActionStyle())
            }
        } else {
            EmptyPane(
                symbol: "checkmark.circle", title: "All clear", text: "Nothing of this kind in the folders you scanned.",
                tint: Ink.mint)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if layout == .list && tier != .protected {
                Button {
                    withAnimation(still ? nil : Motion.touch) {
                        model.query.origin = ""
                        model.query.category = .all
                    }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28).background(Ink.panel, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Back").accessibilityIdentifier("back")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).sectionTitle().lineLimit(1).truncationMode(.middle)
                Text(detailText).secondaryText(12).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 4)
            if tier != .high && tier != .protected {
                selectAll(filter).accessibilityIdentifier("select-all")
            } else if tier == .high {
                Button("Select this page") { model.select(page.items, true) }.buttonStyle(LinkStyle())
                    .disabled(loading || !page.items.contains(where: \.canSelect))
            }
        }.frame(height: 40).padding(.horizontal, 10)
    }

    private var title: String {
        if !model.query.origin.isEmpty { return AppInfo.find(model.query.origin).name }
        if tier == .protected { return tier.label }
        return tier == .recommended ? BrisaCore.Category.cache.title : model.query.category.title
    }
    private var detailText: String {
        if layout == .apps {
            let apps = groups.count == 1 ? "1 app" : Fmt.count(groups.count) + " apps"
            return apps + " · " + Fmt.bytes(groups.reduce(Int64(0)) { $0 + $1.tally.bytes })
        }
        return "\(Fmt.items(page.count)) · \(Fmt.bytes(page.bytes))"
    }

    private func selectAll(_ query: Query) -> some View {
        Button("Select all") {
            marking = true
            Task {
                await model.markAll(query)
                marking = false
            }
        }.buttonStyle(LinkStyle()).disabled(marking || loading)
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    switch layout {
                    case .apps:
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            GroupRow(group: group, focused: focusedGroup?.id == group.id, mark: toggle) {
                                focusedGroup = group
                                listFocused = true
                            } open: {
                                model.query.origin = group.origin
                            }.entrance(index).id(group.id)
                        }
                    case .sections:
                        ForEach(tier.categories) { category in
                            if let part = sections[category], part.count > 0 { section(category, part) }
                        }
                    case .list: ForEach(page.items) { item in row(item).id("\(item.id)") }
                    }
                }.padding(.bottom, 8)
            }
            .id("\(tier)-\(offset)-\(model.query.category)-\(model.query.origin)")
            .focusable().focused($listFocused).focusEffectDisabled()
            .onMoveCommand { direction in move(direction, proxy) }
            .onKeyPress(.space) {
                if layout == .apps {
                    guard let group = focusedGroup else { return .ignored }
                    toggle(group)
                } else {
                    guard let item = focusedItem, item.canSelect else { return .ignored }
                    model.select(item, !model.holds(item))
                }
                return .handled
            }
            .onKeyPress(.return) {
                guard layout == .apps, let group = focusedGroup else { return .ignored }
                model.query.origin = group.origin
                return .handled
            }
        }
    }

    private func row(_ item: Entry) -> some View {
        CandidateRow(item: item, focused: focusedItem?.id == item.id) {
            focusedItem = item
            listFocused = true
        }
    }

    /// One kind of item: what it is, how much it holds and the largest ones.
    @ViewBuilder private func section(_ category: BrisaCore.Category, _ part: Page) -> some View {
        HStack(spacing: 12) {
            TileIcon(symbol: category.symbol, size: 34).foregroundStyle(tier.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title).sectionTitle()
                Text("\(Fmt.items(part.count)) · \(Fmt.bytes(part.bytes))").secondaryText(12).monospacedDigit()
            }
            Spacer(minLength: 4)
            if category.allowsBulkSelection && tier != .high {
                selectAll(only(category)).accessibilityIdentifier("select-\(category)")
            }
            if part.count > part.items.count {
                Button("See all") {
                    withAnimation(still ? nil : Motion.touch) { model.query.category = category }
                }.buttonStyle(LinkStyle()).accessibilityIdentifier("open-\(category)")
            }
        }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
        ForEach(part.items) { item in row(item).id("\(category)-\(item.id)") }
        Color.clear.frame(height: 10)
    }

    private func only(_ category: BrisaCore.Category) -> Query {
        var query = filter
        query.category = category
        return query
    }

    private func move(_ direction: MoveCommandDirection, _ proxy: ScrollViewProxy) {
        guard direction == .up || direction == .down else { return }
        let step = direction == .down ? 1 : -1
        if layout == .apps {
            let position = groups.firstIndex { $0.id == focusedGroup?.id } ?? 0
            guard groups.indices.contains(position + step) else { return }
            focusedGroup = groups[position + step]
            proxy.scrollTo(groups[position + step].id)
        } else {
            let items = visible
            let position = items.firstIndex { $0.id == focusedItem?.id } ?? 0
            guard items.indices.contains(position + step) else { return }
            let next = items[position + step]
            focusedItem = next
            let place = tier.categories.first { sections[$0]?.items.contains { $0.id == next.id } == true }
            proxy.scrollTo(layout == .sections ? "\(place ?? .all)-\(next.id)" : "\(next.id)")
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

    // MARK: Detail

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if layout == .apps, let group = focusedGroup {
                    groupDetail(group)
                } else if layout != .apps, let item = focusedItem {
                    itemDetail(item)
                } else {
                    Text("Choose an item").secondaryText()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }.scrollIndicators(.never)
    }

    @ViewBuilder private func itemDetail(_ item: Entry) -> some View {
        ItemIcon(item: item, size: 60)
        ItemName(item.title)
        Advice(tier: item.tier, reason: item.impact)
        VStack(spacing: 9) {
            DetailLine("Size", (item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes))
            DetailLine("Changed", Fmt.date(item.date))
            DetailLine("Found as", item.reasons(model.query.criteria).map(\.title).joined(separator: ", "))
        }.padding(.vertical, 4)
        if item.kind == .file && !item.cache {
            Button("Preview") { preview = URL(fileURLWithPath: item.path) }.buttonStyle(ActionStyle())
        }
        CheckButton(paths: [item.path])
        PlaceLink(path: item.path, home: model.home)
    }

    @ViewBuilder private func groupDetail(_ group: CacheGroup) -> some View {
        let info = AppInfo.find(group.origin)
        AppIcon(info: info, size: 60)
        ItemName(info.name)
        Advice(
            tier: .recommended, reason: "Temporary files. The app may download them again, and your documents stay.")
        VStack(spacing: 9) {
            DetailLine("Size", Fmt.bytes(group.tally.bytes))
            DetailLine("Files", Fmt.count(group.tally.count))
        }.padding(.vertical, 4)
        Button("See files") { model.query.origin = group.origin }.buttonStyle(ActionStyle())
        PlaceLink(path: (model.scope?.caches ?? "") + "/" + group.origin, home: model.home)
    }

    // MARK: Footer

    /// Grows out of a hint as soon as something is selected, and says how careful the selection is.
    private var footer: some View {
        let count = model.selected.count
        let ready = model.tiers[.recommended]?[.cache] ?? Tally()
        return HStack(spacing: 14) {
            hand(count > 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 0 ? "Nothing selected" : "\(Fmt.count(count)) selected · \(Fmt.bytes(model.selectedBytes))")
                    .font(count == 0 ? Face.text(14, .medium) : Face.display(20)).monospacedDigit()
                    .foregroundStyle(count == 0 ? Ink.muted : Ink.text)
                    .accessibilityIdentifier("selection-summary")
                if model.busy && count > 0 {
                    Text("The scan has to end before the review").secondaryText(12)
                } else if let notice = model.notice {
                    Text(notice).font(Face.text(12)).foregroundStyle(Ink.gold)
                } else if count > 0 {
                    mix
                }
            }.lineLimit(1).steady()
            Spacer()
            if count > 0 {
                Button("Clear") { model.unmarkAll() }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityIdentifier("clear-selection").transition(.opacity)
            } else if ready.count > 0 && !seeking {
                Button("Select recommended · " + Fmt.bytes(ready.bytes)) { recommend() }
                    .buttonStyle(ActionStyle(primary: true)).disabled(marking)
                    .accessibilityIdentifier("select-recommended").transition(.opacity)
            }
            Button("Review cleanup") { modal = model.review() }.buttonStyle(ActionStyle(primary: count > 0))
                .disabled(count == 0 || marking || model.busy).accessibilityIdentifier("review-selection")
        }.padding(.horizontal, 14).frame(height: 64).card(32)
            .animation(still ? nil : Motion.touch, value: count == 0)
    }

    private func recommend() {
        marking = true
        Task {
            await model.markRecommended()
            marking = false
        }
    }

    private func hand(_ full: Bool) -> some View {
        ZStack {
            Circle().fill(Ink.track)
            Circle().fill(Ink.pink).scaleEffect(full ? 1 : 0.2).opacity(full ? 1 : 0)
            Image(systemName: "hand.tap").foregroundStyle(Ink.muted).opacity(full ? 0 : 1)
            CheckLine().trim(from: 0, to: full ? 1 : 0)
                .stroke(Ink.background, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .padding(11)
        }.frame(width: 36, height: 36).accessibilityHidden(true)
    }

    private var mix: some View {
        HStack(spacing: 12) {
            ForEach([Tier.recommended, .check, .high]) { tier in
                if let part = model.selectedTiers[tier], part > 0 {
                    HStack(spacing: 5) {
                        Circle().fill(tier.color).frame(width: 7, height: 7)
                        Text(Fmt.count(part) + " " + tier.label.lowercased()).secondaryText(12).monospacedDigit()
                    }
                }
            }
        }
    }
}
