import BrisaCore
import SwiftUI

/// What the person looks for by name, in the whole Mac. Apps come first, then folders, then files. Each result says how
/// careful to be with it, in the same words of the rest of Cleanup, and what is chosen here joins the same selection.
struct FindView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Seeker.self) private var seeker
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    @Binding var preview: URL?
    /// Counts the times the person goes from the field to the results.
    let entering: Int
    @State private var focused: Int64?
    /// Folders that will be chosen as soon as they are read.
    @State private var waiting = Set<Int64>()
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if seeker.remains == nil { kinds }
            if seeker.isEmpty {
                lesson
            } else {
                GeometryReader { geo in
                    let wide = geo.size.width >= 940
                    HStack(alignment: .top, spacing: 20) {
                        results(wide).frame(maxWidth: .infinity, maxHeight: .infinity)
                        if shown != nil {
                            detail.frame(width: wide ? 270 : 226).frame(maxHeight: .infinity).card()
                        }
                    }
                }
            }
        }
        .onChange(of: entering) { _, _ in
            guard let first = items.first else { return }
            focused = first.id
            listFocused = true
        }
        .onChange(of: seeker.stage) { _, stage in
            if stage == .done { AccessibilityNotification.Announcement(count).post() }
        }
        .onChange(of: items.map(\.id)) { _, ids in
            if let focused, !ids.contains(focused) { self.focused = nil }
        }
    }

    private var items: [Found] { seeker.remains?.items.map(\.item) ?? seeker.answer.items }
    /// Without a choice, the details are of the most likely one.
    private var shown: Found? {
        if let remains = seeker.remains, focused == nil { return remains.app }
        return items.first { $0.id == focused } ?? items.first
    }

    // MARK: Filters

    /// Kinds are also a way to begin: every app, or every video, without a word.
    private var kinds: some View {
        HStack(spacing: 5) {
            ForEach(Genre.allCases) { genre in
                KindChip(genre: genre, active: seeker.wanted.genre == genre) { seeker.wanted.genre = genre }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Kind")
    }

    private var filters: some View {
        @Bindable var seeker = seeker
        return HStack(spacing: 6) {
            PillMenu(label: "Size", title: seeker.wanted.size.label) {
                Picker("Size", selection: $seeker.wanted.size) {
                    ForEach(Wanted.Size.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.inline)
            }
            PillMenu(label: "Date", title: seeker.wanted.age.label) {
                Picker("Date", selection: $seeker.wanted.age) {
                    ForEach(Wanted.Age.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.inline)
            }
            PillMenu(label: "Sort by", title: seeker.wanted.order.rawValue) {
                Picker("Sort by", selection: $seeker.wanted.order) {
                    ForEach(Wanted.Order.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.inline)
            }
        }
    }

    // MARK: Before the words

    private struct Example: Identifiable {
        let symbol, title, text: String
        let act: (Seeker, Router) -> Void
        var id: String { title }
    }
    private static let byName = [
        Example(symbol: "textformat", title: "report 2025", text: "Words in any order") { $1.search = "report 2025" },
        Example(symbol: "doc", title: ".dmg", text: "How the name ends") { $1.search = ".dmg" },
        Example(symbol: "folder", title: "~/Downloads", text: "What a folder has") { $1.search = "~/Downloads" },
    ]
    private static let byKind = [
        Example(symbol: "app", title: "Every app", text: "With what it leaves") { seeker, _ in seeker.wanted.genre = .apps },
        Example(symbol: "externaldrive", title: "Over 1 GB", text: "Wherever it is") { seeker, _ in seeker.wanted.size = .huge },
        Example(symbol: "clock", title: "Not used in a year", text: "Over 100 MB") { seeker, _ in
            var wanted = Wanted()
            wanted.age = .year
            wanted.size = .large
            seeker.wanted = wanted
        },
    ]

    private var lesson: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindRest(symbol: "magnifyingglass", tint: Ink.pink).frame(width: 200, height: 101).entrance()
            Text("Find anything on this Mac").font(Face.display(26)).padding(.top, 18).entrance(1)
            Text("Type part of a name, or begin with one of these.").secondaryText(14).padding(.top, 4).entrance(1)
            VStack(spacing: 10) {
                ForEach(Array([Self.byName, Self.byKind].enumerated()), id: \.offset) { row, examples in
                    HStack(spacing: 10) {
                        ForEach(examples) { example in
                            ExampleCard(symbol: example.symbol, title: example.title, text: example.text) {
                                example.act(seeker, router)
                            }
                        }
                    }.entrance(row + 2)
                }
            }.frame(maxWidth: 680).padding(.top, 24)
            Spacer(minLength: 0)
        }.lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Results

    private func results(_ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let remains = seeker.remains { remainsHeader(remains) } else { bar }
            if items.isEmpty { nothing } else { list(wide) }
            if let remains = seeker.remains {
                if !remains.closed.isEmpty && !items.isEmpty {
                    HStack(spacing: 10) {
                        line("\(closed(remains)) did not open. More may be there.", symbol: "lock")
                            .help(remains.closed.joined(separator: ", "))
                        Button("Give access") { router.permissions = true }.buttonStyle(LinkStyle()).padding(.trailing, 10)
                    }
                }
            } else {
                limits
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            if seeker.busy { ProgressView().controlSize(.small) }
            Text(count).secondaryText(13).monospacedDigit().lineLimit(1).accessibilityIdentifier("found-count")
            InfoTip(
                "The index of macOS answers first. Then Brisa reads the names in your folders, hidden ones and caches too. What is inside an app or a package goes with it, so it is not in the list."
            )
            Spacer(minLength: 4)
            filters
        }.frame(height: 34).padding(.leading, 10)
    }
    private var count: String {
        let total = seeker.answer.total
        if total == 0 { return seeker.busy ? "Looking…" : "No items" }
        return Fmt.items(total) + (seeker.gaps.contains(.full) ? " or more" : "")
    }

    @ViewBuilder private var nothing: some View {
        if let remains = seeker.remains, !remains.looking, !remains.closed.isEmpty {
            // Nobody can say that nothing was left without having looked.
            EmptyPane(
                symbol: "lock", title: "Not everything could be read",
                text: "\(closed(remains)) did not open, so something of this app may still be there.", tint: Ink.gold
            ) {
                Button("Give access") { router.permissions = true }.buttonStyle(ActionStyle())
                    .accessibilityIdentifier("open-closed")
            }
        } else if seeker.remains?.looking == false {
            EmptyPane(
                symbol: "checkmark.circle", title: "Nothing left behind",
                text: "The Library has nothing with the name of this app.", tint: Ink.mint)
        } else if seeker.remains != nil || seeker.busy {
            VStack(spacing: 12) {
                WindRest(symbol: "magnifyingglass", tint: Ink.muted).frame(width: 200, height: 101)
                Text(seeker.stage == .deeper ? "Reading the folders one by one…" : "Looking…").secondaryText(14)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyPane(symbol: "magnifyingglass", title: "Nothing found", text: hint) {
                if seeker.wanted.filtered && !router.search.isEmpty {
                    Button("Look without filters") {
                        var wanted = Wanted()
                        wanted.text = seeker.wanted.text
                        seeker.wanted = wanted
                    }.buttonStyle(ActionStyle()).accessibilityIdentifier("drop-filters")
                }
            }
        }
    }
    private func closed(_ remains: Seeker.Remains) -> String {
        let names = remains.closed.map { ($0 as NSString).lastPathComponent }
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        // Two names already say what kind of place it is.
        guard names.count < 4 else { return names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more folders" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
    private var hint: String {
        seeker.wanted.filtered && !router.search.isEmpty
            ? "Nothing with this name has the kind, the size and the date you chose."
            : "Try fewer letters, another word or only the ending, like .pdf."
    }

    /// Something that was not found is not always something that is not there, so the limits stay in sight.
    @ViewBuilder private var limits: some View {
        if !seeker.answer.waiting.isEmpty && seeker.wanted.filtered && !seeker.reading.isEmpty {
            let left = seeker.answer.waiting.count
            line("Reading \(left == 1 ? "1 more app or folder" : Fmt.count(left) + " more apps and folders")", symbol: "wind")
        } else if seeker.stage == .deeper && !items.isEmpty {
            line("Still reading hidden folders and caches", symbol: "wind")
        } else if seeker.gaps.contains(.full) {
            line("Too many to show. One more word helps.", symbol: "text.magnifyingglass")
        } else if seeker.gaps.contains(.index) {
            line("Spotlight is off, busy or still learning, so Brisa read the folders.", symbol: "clock")
        } else if seeker.gaps.contains(.closed) && seeker.stage == .done {
            HStack(spacing: 10) {
                line("Some folders stay closed without Full Disk Access.", symbol: "lock")
                Button("Allow") { router.permissions = true }.buttonStyle(LinkStyle()).padding(.trailing, 10)
            }
        }
    }
    private func line(_ text: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
            Text(text).font(Face.text(12)).lineLimit(1)
            Spacer(minLength: 0)
        }.foregroundStyle(Ink.muted).padding(.horizontal, 10).frame(height: 22).accessibilityIdentifier("search-limits")
    }

    private func list(_ wide: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let remains = seeker.remains {
                        ForEach(remains.items) { trace in row(trace.item, trace.part.rawValue, wide) }
                    } else {
                        ForEach(seeker.answer.parts) { part in section(part, wide) }
                    }
                }.padding(.bottom, 8)
            }
            .focusable().focused($listFocused).focusEffectDisabled()
            .onMoveCommand { move($0, proxy) }
            .onKeyPress(.space) {
                guard let item = shown, item.entry.mayGo else { return .ignored }
                toggle(item)
                return .handled
            }
            .onKeyPress(.return) {
                guard let item = shown else { return .ignored }
                preview = URL(fileURLWithPath: item.path)
                return .handled
            }
            .onExitCommand { router.finding = true }
            .accessibilityIdentifier("found-list")
        }
    }

    @ViewBuilder private func section(_ part: Answer.Part, _ wide: Bool) -> some View {
        if seeker.answer.parts.count > 1 || part.total > part.items.count {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                // In the order of size or date everything is in one list.
                let rest = seeker.wanted.order == .best ? "Files" : "Everything"
                Text(part.genre == .all ? rest : part.genre.rawValue).sectionTitle()
                Text(Fmt.count(part.total)).secondaryText(13).monospacedDigit()
                Spacer(minLength: 4)
                if part.total > part.items.count && part.genre != .all && seeker.wanted.genre == .all {
                    Button("See all") {
                        withAnimation(still ? nil : Motion.touch) { seeker.wanted.genre = part.genre }
                    }.buttonStyle(LinkStyle()).accessibilityIdentifier("all-\(part.genre)")
                }
            }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
        }
        ForEach(part.items) { item in row(item, nil, wide) }
        if part.total > part.items.count && (part.genre == .all || seeker.wanted.genre == part.genre) {
            Button("Show more") { seeker.more() }.buttonStyle(LinkStyle()).padding(12)
        }
        Color.clear.frame(height: 8)
    }

    private func row(_ item: Found, _ note: String?, _ wide: Bool) -> some View {
        FoundRow(
            item: item, note: note, wide: wide, focused: shown?.id == item.id && (focused != nil || seeker.remains == nil),
            waiting: waiting.contains(item.id), mark: { toggle(item) }
        ) {
            focused = item.id
            listFocused = true
        }
        .id(item.id)
        .onAppear { seeker.measure(item) }.onDisappear { seeker.leave(item) }
    }

    /// A folder is read whole before it is chosen, because something inside may have to stay.
    private func toggle(_ item: Found) {
        focused = item.id
        if model.holds(item.entry) { return model.pick(item.entry, false) }
        guard item.entry.mayGo, !waiting.contains(item.id) else { return }
        guard item.entry.glance else { return model.pick(item.entry, true) }
        waiting.insert(item.id)
        Task {
            let entry = await seeker.whole(item)
            waiting.remove(item.id)
            guard let entry else { return }
            model.pick(entry, true)
            if !entry.canSelect { model.notice = "“\(item.title)” stays. " + entry.impact }
        }
    }

    private func move(_ direction: MoveCommandDirection, _ proxy: ScrollViewProxy) {
        guard direction == .up || direction == .down else { return }
        let items = items
        let position = items.firstIndex { $0.id == focused } ?? -1
        // Up from the first one goes back to the field.
        if direction == .up && position <= 0 {
            router.finding = true
            return
        }
        let next = position + (direction == .down ? 1 : -1)
        guard items.indices.contains(next) else { return }
        focused = items[next].id
        proxy.scrollTo(items[next].id)
    }

    // MARK: What an app leaves

    private func remainsHeader(_ remains: Seeker.Remains) -> some View {
        HStack(spacing: 12) {
            Button { seeker.closeTrace() } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28).background(Ink.panel, in: Circle()).contentShape(Circle())
            }.buttonStyle(.plain).accessibilityLabel("Back").accessibilityIdentifier("back-to-results")
            VStack(alignment: .leading, spacing: 2) {
                Text("Left by " + remains.app.title).sectionTitle().lineLimit(1).truncationMode(.middle)
                Text("In your Library. Removing the app does not take these.").secondaryText(12).lineLimit(1)
            }
            Spacer(minLength: 4)
            if remains.looking { ProgressView().controlSize(.small) }
        }.frame(height: 44).padding(.horizontal, 10)
    }

    // MARK: Detail

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let item = shown { facts(item) } else { Text("Choose an item").secondaryText() }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }.scrollIndicators(.never).accessibilityIdentifier("found-detail")
    }

    @ViewBuilder private func facts(_ item: Found) -> some View {
        let entry = item.entry
        ItemIcon(item: entry, size: 60)
        ItemName(item.title)
        Advice(tier: entry.tier, reason: entry.impact)
        VStack(spacing: 9) {
            if entry.glance {
                if seeker.reads(item.path) {
                    DetailLine("Size", "Measuring…")
                } else {
                    // Reading it would open a question of macOS, so it waits for the person.
                    HStack {
                        Text("Size").secondaryText(12)
                        Spacer(minLength: 8)
                        Button("Measure") { Task { _ = await seeker.whole(item) } }.buttonStyle(LinkStyle())
                    }
                }
            } else if entry.kind == .file || entry.mayGo {
                DetailLine("Size", (entry.incomplete ? "≥ " : "") + Fmt.bytes(entry.bytes))
            }
            DetailLine("Kind", entry.type)
            if let used = item.used { DetailLine("Last opened", Fmt.date(used)) }
            DetailLine("Changed", Fmt.date(entry.date))
        }.padding(.vertical, 4)
        if item.genre == .apps && entry.mayGo && seeker.remains == nil {
            Button("Find what it leaves") { Task { await seeker.trace(item) } }.buttonStyle(ActionStyle())
                .accessibilityIdentifier("find-leftovers")
        }
        if entry.kind == .file && entry.care != .link {
            Button("Preview") { preview = URL(fileURLWithPath: item.path) }.buttonStyle(ActionStyle())
        }
        CheckButton(paths: [item.path])
        PlaceLink(path: item.path, home: model.home)
    }
}

extension Found {
    /// With its own icon beside it, an app needs no extension.
    var title: String { label.map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 } ?? entry.title }
}

extension Genre {
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .apps: "app"
        case .folders: "folder"
        case .documents: "doc.text"
        case .images: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .archives: "shippingbox"
        case .others: "ellipsis"
        }
    }
}

private struct KindChip: View {
    let genre: Genre
    let active: Bool
    let choose: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                Image(systemName: genre.symbol).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active ? Ink.pink : Ink.muted)
                Text(genre.rawValue).font(Face.text(12, .bold)).foregroundStyle(active || hovering ? Ink.text : Ink.muted)
            }
            .lineLimit(1).fixedSize().padding(.horizontal, 11).frame(height: 30)
            .background(active ? Ink.raised : Ink.panel, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel(genre.rawValue)
            .accessibilityIdentifier("kind-\(genre)").accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A search ready to be tried, which also shows what the field understands.
private struct ExampleCard: View {
    let symbol, title, text: String
    let act: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.muted)
                    .frame(width: 34, height: 34).background(Ink.track, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Face.text(13, .bold))
                    Text(text).secondaryText(12)
                }
                Spacer(minLength: 0)
            }.padding(12).background(Ink.text.opacity(hovering ? 0.03 : 0)).card(16).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel(title + ", " + text)
    }
}

private struct FoundRow: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Seeker.self) private var seeker
    let item: Found
    /// What an app uses it for, among the things it leaves.
    let note: String?
    let wide, focused, waiting: Bool
    let mark: () -> Void
    let choose: () -> Void

    var body: some View {
        let entry = item.entry
        HStack(spacing: 8) {
            if waiting {
                ProgressView().controlSize(.small).frame(width: 28, height: 28).accessibilityLabel("Reading " + item.title)
            } else if entry.mayGo {
                Mark(label: "Select " + entry.name, value: model.holds(entry) ? .on : .off, action: mark)
            } else {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Ink.muted)
                    .frame(width: 28, height: 28).help(entry.impact).accessibilityLabel("Protected")
            }
            Button(action: choose) {
                HStack(spacing: 12) {
                    ItemIcon(item: entry, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text(place).secondaryText(12).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    badge(entry.tier)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(size).font(Face.text(14, .bold)).monospacedDigit()
                            .foregroundStyle(entry.glance ? Ink.muted : Ink.text)
                        Text(Fmt.date(item.date)).secondaryText(12)
                    }.fixedSize().frame(minWidth: 86, alignment: .trailing)
                }.frame(height: 54).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path).accessibilityLabel(spoken).accessibilityHint(entry.impact)
                .accessibilityIdentifier("found-" + entry.name)
        }.padding(.leading, 6).padding(.trailing, 12).rowSurface(active: focused)
    }

    private var place: String {
        let folder = Fmt.path((item.path as NSString).deletingLastPathComponent, home: model.home)
        return note.map { $0 + " · " + folder } ?? folder
    }
    /// A folder that was not read yet has no size, and none is made up.
    private var size: String {
        let entry = item.entry
        if entry.glance { return seeker.reading.contains(item.id) ? "…" : "—" }
        if !entry.mayGo && entry.kind != .file { return "—" }
        return (entry.incomplete ? "≥ " : "") + Fmt.bytes(entry.bytes)
    }
    private var spoken: String {
        "\(item.title), \(item.entry.tier.label), \(item.entry.glance ? "size not read yet" : size), \(place)"
    }
    /// The word stays where there is room. In a small window the symbol has it in its help, and what stays already has
    /// a lock in the place of the box.
    @ViewBuilder private func badge(_ tier: Tier) -> some View {
        if wide {
            TierBadge(tier: tier)
        } else if tier != .protected {
            Image(systemName: tier.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tier.color)
                .help(tier.label)
        }
    }
}
