import BrisaCore
import SwiftUI

struct Explorer: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Router.self) private var router
    @State private var page = Page()
    @State private var offset = 0
    @State private var arcs = [Arc]()
    @State private var hover: Arc?
    @State private var highlighted: Entry?
    @State private var loading = true

    private var parent: Int64 { model.trail.last?.id ?? 0 }
    private var total: Int64 { model.trail.last?.bytes ?? model.status.bytes }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Início") { navigate([]) }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                if model.trail.count > 3 {
                    Button("…") { navigate(Array(model.trail.dropLast(3))) }.accessibilityLabel(
                        "Subir três níveis")
                }
                ForEach(model.trail.suffix(3)) { entry in
                    Text("›").foregroundStyle(Ink.muted)
                    Button(entry.name) { navigate(Array(model.trail.prefix { $0.id != entry.id }) + [entry]) }
                        .buttonStyle(.plain).lineLimit(1).truncationMode(.middle).help(entry.path)
                }
                Spacer()
                Button("Subir", systemImage: "arrow.up") { navigate(Array(model.trail.dropLast())) }
                    .disabled(model.trail.isEmpty)
                if let item = model.trail.last, model.canReview {
                    Button("Revisar nesta pasta") { review(item) }
                }
            }
            HStack(spacing: 16) {
                VStack(spacing: 10) {
                    Sunburst(arcs: arcs, total: total, hover: $hover, highlighted: highlighted, open: open)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    let item = hover?.entry ?? highlighted
                    Text(
                        hover != nil && hover?.entry == nil
                            ? "Outros · consulte a lista" : item?.path ?? "Selecione uma pasta para explorar"
                    )
                    .lineLimit(1).truncationMode(.middle).help(item?.path ?? "").secondaryText(12)
                    Text(Fmt.bytes(hover?.bytes ?? item?.bytes ?? total)).fontWeight(.semibold)
                }.padding(16).frame(maxWidth: .infinity).card()
                list.frame(maxWidth: .infinity).card()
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
                arcs = segments
                loading = false
            } catch {
                if !Task.isCancelled {
                    model.errorText = error.localizedDescription
                    loading = false
                }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            if loading && page.items.isEmpty {
                ProgressView("Lendo pasta…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if page.count == 0 {
                EmptyPane(
                    symbol: "folder", title: router.search.isEmpty ? "Pasta sem itens visíveis" : "Nada encontrado aqui",
                    text: router.search.isEmpty
                        ? "Ela pode estar vazia ou ter sido ignorada na leitura."
                        : "A busca considera só os nomes deste nível.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(page.items) { item in
                            HStack(spacing: 10) {
                                Circle().fill(color(item)).frame(width: 8, height: 8)
                                Button {
                                    open(item)
                                } label: {
                                    HStack {
                                        Image(systemName: Fmt.icon(item)).foregroundStyle(Ink.muted)
                                        Text(item.name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes))
                                            .monospacedDigit()
                                        if item.kind == .directory {
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).help(item.path)
                                Menu {
                                    Button("Mostrar no Finder") { reveal(item) }
                                    if model.canReview && !item.reasons(model.query.criteria).isEmpty {
                                        Button("Ver na revisão") { review(item) }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                }.menuStyle(.borderlessButton).fixedSize()
                                    .accessibilityLabel("Ações de " + item.name)
                            }.padding(.horizontal, 13).frame(height: 43)
                                .background(
                                    (hover?.entry?.id ?? highlighted?.id) == item.id ? Ink.raised : Color.clear)
                            Divider()
                        }
                    }
                }.id("\(parent)-\(offset)").opacity(loading ? 0.55 : 1)
            }
            Divider()
            PageBar(offset: offset, count: page.count) { offset = $0 }
        }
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
    private func reveal(_ item: Entry) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }
    private func review(_ item: Entry) {
        model.query.clearFilters()
        model.query.location = item.path
        router.go(.cleanup)
    }
}

private struct Sunburst: View {
    let arcs: [Arc]
    let total: Int64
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
                        Circle().stroke(Ink.raised, lineWidth: radius * 0.17)
                            .frame(width: radius * 0.79, height: radius * 0.79)
                    }
                    ForEach(groups.keys.sorted(), id: \.self) { key in
                        if let group = groups[key], let arc = group.first {
                            Rings(arcs: group).fill(color(arc).opacity(0.97 - Double(arc.level) * 0.12))
                        }
                    }
                    Rings(arcs: arcs).stroke(Ink.panel, lineWidth: 1.4)
                    if let focus = hover?.entry ?? highlighted,
                        let arc = arcs.first(where: { $0.entry?.id == focus.id })
                    {
                        Rings(arcs: [arc]).fill(color(arc))
                        Rings(arcs: [arc]).stroke(Ink.text, lineWidth: 1.4)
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
                VStack(spacing: 2) {
                    Text(Fmt.bytes(total)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .minimumScaleFactor(0.55)
                    if let value = hover?.bytes, total > 0 {
                        Text(Fmt.percent(100 * Double(value) / Double(total))).secondaryText(11)
                    }
                }.frame(width: max(1, radius * 0.54)).allowsHitTesting(false)
            }.accessibilityElement(children: .ignore).accessibilityLabel(
                "Distribuição radial. " + Fmt.bytes(total) + ". Use a lista para navegar.")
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
        let ring = (hypot(x, y) / radius - 0.31) / 0.17
        guard ring >= 0 && ring < 4 else { return nil }
        let angle = (atan2(Double(y), Double(x)) / (2 * .pi) + 1.25).truncatingRemainder(dividingBy: 1)
        return arcs.first { $0.level == Int(ring) && angle >= $0.start && angle < $0.end }
    }
}

/// A shape, unlike a canvas, also draws on Macs without a supported GPU.
private struct Rings: Shape {
    let arcs: [Arc]
    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) * 0.49
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var output = Path()
        for arc in arcs {
            let inner = radius * (0.31 + 0.17 * Double(arc.level))
            let start = Angle.degrees(360 * arc.start - 90)
            let end = Angle.degrees(360 * arc.end - 90)
            var path = Path()
            path.addArc(
                center: center, radius: inner + radius * 0.17, startAngle: start, endAngle: end, clockwise: false)
            path.addArc(center: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
            path.closeSubpath()
            output.addPath(path)
        }
        return output
    }
}
