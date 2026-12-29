import BrisaCore
import SwiftUI

struct Explorer: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(Guardian.self) private var guardian
    @State private var page = Page()
    @State private var offset = 0
    @State private var arcs = [Arc]()
    @State private var hover: Arc?
    @State private var highlighted: Entry?
    @State private var loading = true
    /// The chart unrolls, like the wind around the logo, each time a folder opens.
    @State private var reveal = 0.0
    @Environment(\.still) private var still

    private var parent: Int64 { model.trail.last?.id ?? 0 }
    private var total: Int64 { model.trail.last?.bytes ?? model.status.bytes }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                trail
                Spacer(minLength: 12)
                if !model.selected.isEmpty {
                    Button("Review cleanup · " + Fmt.bytes(model.selectedBytes)) { router.go(.cleanup) }
                        .buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("review-picked")
                } else if let item = model.trail.last, model.canReview {
                    Button("Review this folder") { review(item) }.buttonStyle(ActionStyle(quiet: true))
                }
                SearchField(placeholder: "Search this level")
            }.frame(height: 34)
            HStack(spacing: 32) {
                Sunburst(
                    arcs: arcs, total: total, name: model.trail.last?.name ?? "Everything", reveal: reveal,
                    hover: $hover, highlighted: highlighted, open: open
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                list.frame(maxWidth: .infinity)
            }
        }
        .onChange(of: router.search) { _, _ in offset = 0 }
        .task(id: "\(parent):\(offset):\(router.search)") {
            guard let index = model.db else { return }
            loading = true
            do {
                if !router.search.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
                let loaded = try await index.children(parent, search: router.search, offset: offset)
                let segments = try await index.arcs(parent: parent, total: total)
                guard !Task.isCancelled else { return }
                page = loaded
                let same = arcs.map { $0.entry?.id } == segments.map { $0.entry?.id }
                arcs = segments
                if !same && !still {
                    reveal = 0
                    withAnimation(Motion.reveal) { reveal = 1 }
                } else {
                    reveal = 1
                }
                loading = false
            } catch {
                if !Task.isCancelled {
                    model.errorText = error.localizedDescription
                    loading = false
                }
            }
        }
    }

    /// Path from the start to the current folder. Each part goes back to it.
    private var trail: some View {
        HStack(spacing: 6) {
            Button {
                navigate(Array(model.trail.dropLast()))
            } label: {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28).background(Ink.panel, in: Circle()).contentShape(Circle())
            }.buttonStyle(.plain).foregroundStyle(Ink.text).disabled(model.trail.isEmpty)
                .opacity(model.trail.isEmpty ? 0.35 : 1).help("Up one level").accessibilityLabel("Up")
                .padding(.trailing, 4)
            crumb("Home", last: model.trail.isEmpty) { navigate([]) }
            if model.trail.count > 3 {
                Text("›").foregroundStyle(Ink.muted)
                crumb("…", last: false) { navigate(Array(model.trail.dropLast(3))) }
                    .accessibilityLabel("Up three levels")
            }
            ForEach(model.trail.suffix(3)) { entry in
                Text("›").foregroundStyle(Ink.muted)
                crumb(entry.name, last: entry.id == model.trail.last?.id) {
                    navigate(Array(model.trail.prefix { $0.id != entry.id }) + [entry])
                }.help(entry.path)
            }
        }
    }
    private func crumb(_ name: String, last: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(Face.text(14, last ? .bold : .regular))
                .foregroundStyle(last ? Ink.text : Ink.muted).lineLimit(1).truncationMode(.middle)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var list: some View {
        VStack(spacing: 4) {
            if loading && page.items.isEmpty {
                ProgressView("Reading…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if page.count == 0 {
                EmptyPane(
                    symbol: "folder", title: router.search.isEmpty ? "Nothing to show" : "Nothing found",
                    text: router.search.isEmpty
                        ? "This folder is empty or was skipped."
                        : "The search looks at this level only.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) { ForEach(page.items) { row($0) } }
                }.id("\(parent)-\(offset)").opacity(loading ? 0.55 : 1)
            }
            if page.count > PageBar.size { PageBar(offset: offset, count: page.count) { offset = $0 } }
        }
    }

    /// The line under each row is its share of the current folder, in the color of its arc.
    private func row(_ item: Entry) -> some View {
        HStack(spacing: 6) {
            Button {
                open(item)
            } label: {
                HStack(spacing: 10) {
                    ItemIcon(item: item, size: 22)
                    Text(item.name).font(Face.text(13, .medium)).lineLimit(1).truncationMode(.middle)
                    if model.selected[item.id] != nil {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Ink.pink)
                            .accessibilityLabel("Selected for cleanup")
                    }
                    Spacer(minLength: 8)
                    Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes)).font(Face.text(13, .bold)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                        .opacity(item.kind == .directory ? 1 : 0)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path)
            Menu {
                Button("Show in Finder") { show(item) }
                Button("Check for malware") {
                    router.go(.security)
                    guardian.check([item.path])
                }
                if model.canReview {
                    if !item.reasons(model.query.criteria).isEmpty { Button("Open in Cleanup") { review(item) } }
                    Divider()
                    if model.selected[item.id] != nil {
                        Button("Take out of the cleanup") { model.pick(item, false) }
                    } else if item.canSelect {
                        Button("Select for cleanup") { model.pick(item, true) }
                    } else {
                        // Why it has to stay, in the place where the person looks for the action.
                        Button(item.impact) {}.disabled(true)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                .accessibilityLabel("Actions for " + item.name)
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 38)
        .rowSurface(
            active: (hover?.entry?.id ?? highlighted?.id) == item.id,
            share: total > 0 ? Double(item.bytes) / Double(total) : nil, color: color(item))
        .onHover { inside in hover = inside ? arcs.first { $0.level == 0 && $0.entry?.id == item.id } : nil }
    }

    private func color(_ item: Entry) -> Color {
        guard let arc = arcs.first(where: { $0.level == 0 && $0.entry?.id == item.id }) else { return Ink.muted }
        return Ink.colors[arc.color % Ink.colors.count]
    }
    private func navigate(_ trail: [Entry]) {
        hover = nil
        highlighted = nil
        router.search = ""
        offset = 0
        model.trail = trail
    }
    private func open(_ item: Entry) {
        guard item.kind == .directory else {
            highlighted = item
            return
        }
        guard let index = model.db else { return }
        Task {
            do {
                let next = try await index.trail(to: item)
                if model.db === index { navigate(next) }
            } catch { model.errorText = error.localizedDescription }
        }
    }
    private func show(_ item: Entry) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }
    private func review(_ item: Entry) {
        model.query.clearFilters()
        model.query.location = item.path
        model.query.tier = item.tier
        router.go(.cleanup)
    }
}

private struct Sunburst: View {
    let arcs: [Arc]
    let total: Int64
    let name: String
    let reveal: Double
    @Binding var hover: Arc?
    let highlighted: Entry?
    let open: (Entry) -> Void

    var body: some View {
        GeometryReader { geo in
            let radius = min(geo.size.width, geo.size.height) * 0.49
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let groups = grouped()
            ZStack {
                ZStack {
                    if arcs.isEmpty {
                        Circle().stroke(Ink.track, lineWidth: radius * Rings.band)
                            .frame(width: radius * (2 * Rings.hole + Rings.band))
                    }
                    ForEach(groups.keys.sorted(), id: \.self) { key in
                        if let group = groups[key], let arc = group.first {
                            Rings(arcs: group, reveal: reveal).fill(color(arc).opacity(1 - Double(arc.level) * 0.2))
                        }
                    }
                    Rings(arcs: arcs, reveal: reveal).stroke(Ink.background, lineWidth: 2)
                    if let focus = hover?.entry ?? highlighted,
                        let arc = arcs.first(where: { $0.entry?.id == focus.id })
                    {
                        Rings(arcs: [arc], reveal: reveal).fill(color(arc))
                        Rings(arcs: [arc], reveal: reveal).stroke(Ink.text, lineWidth: 1.4)
                    }
                }.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            hover = hit(point, center, radius)
                        } else {
                            hover = nil
                        }
                    }
                    .onTapGesture { point in if let item = hit(point, center, radius)?.entry { open(item) } }
                VStack(spacing: 3) {
                    let part = hover?.bytes ?? highlighted?.bytes
                    Figure(Fmt.bytes(part ?? total), size: max(16, min(36, radius * 0.17)))
                    Text(hover != nil && hover?.entry == nil ? "Others" : hover?.entry?.name ?? highlighted?.name ?? name)
                        .secondaryText(12).lineLimit(2).multilineTextAlignment(.center).truncationMode(.middle)
                    if let part, total > 0 {
                        Text(Fmt.percent(100 * Double(part) / Double(total))).font(Face.text(12, .bold))
                    }
                }.frame(width: max(1, radius * Rings.hole * 1.62)).allowsHitTesting(false)
            }.accessibilityElement(children: .ignore).accessibilityLabel(
                "Chart of folder sizes, " + Fmt.bytes(total) + ". Use the list to navigate.")
        }
    }

    private func color(_ arc: Arc) -> Color {
        arc.color < 0 ? Ink.raised : Ink.colors[arc.color % Ink.colors.count]
    }

    /// Arcs of the same ring and color share one shape, so that large folders stay light to draw.
    private func grouped() -> [Int: [Arc]] {
        Dictionary(grouping: arcs) { arc in
            arc.level * 100 + (arc.color < 0 ? 99 : arc.color % Ink.colors.count)
        }
    }

    private func hit(_ point: CGPoint, _ center: CGPoint, _ radius: CGFloat) -> Arc? {
        guard radius > 0 else { return nil }
        let x = point.x - center.x
        let y = point.y - center.y
        let ring = (hypot(x, y) / radius - Rings.hole) / Rings.band
        guard ring >= 0 && ring < 4 else { return nil }
        let angle = (atan2(Double(y), Double(x)) / (2 * .pi) + 1.25).truncatingRemainder(dividingBy: 1)
        return arcs.first { $0.level == Int(ring) && angle >= $0.start && angle < $0.end }
    }
}

private struct Rings: Shape {
    /// Radius of the center and thickness of each of the four levels, as parts of the whole radius.
    static let hole: CGFloat = 0.42
    static let band: CGFloat = 0.145
    let arcs: [Arc]
    var reveal = 1.0
    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) * 0.49
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var output = Path()
        for arc in arcs {
            let inner = radius * (Self.hole + Self.band * CGFloat(arc.level))
            let start = Angle.degrees(360 * arc.start * reveal - 90)
            let end = Angle.degrees(360 * arc.end * reveal - 90)
            var path = Path()
            path.addArc(
                center: center, radius: inner + radius * Self.band, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            path.closeSubpath()
            output.addPath(path)
        }
        return output
    }
}
