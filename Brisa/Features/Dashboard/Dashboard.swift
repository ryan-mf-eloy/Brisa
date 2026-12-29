import BrisaCore
import SwiftUI

struct Dashboard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router

    var body: some View {
        GeometryReader { geo in
            // The three metrics always share one row, also at the minimum window size.
            let columns = 3
            let w = (geo.size.width - CGFloat(columns + 1) * 24) / CGFloat(columns)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero.padding(.horizontal, 24).padding(.top, 12)
                    tabs.padding(.top, 30)
                    VStack(alignment: .leading, spacing: 23) {
                        Text("Métricas").sectionTitle().accessibilityIdentifier("metrics-heading")
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: columns),
                            spacing: 24
                        ) {
                            cpu
                            ram
                            cache
                        }.environment(\.metricHeight, min(440, max(360, w * 1.26)))
                        disk
                        Note(
                            "A RAM é uma estimativa. O cache exibido ocupa espaço no disco. A pressão é informada separadamente pelo macOS."
                        )
                    }.padding(24)
                }
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 22) {
            Image(systemName: "laptopcomputer").font(.system(size: 29, weight: .medium))
                .foregroundStyle(Ink.coral).frame(width: 60, height: 60)
                .background(Ink.raised, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Meu Mac").pageTitle()
                    Text(monitor.reading == nil ? "INICIANDO" : "LOCAL").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Ink.muted).padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Ink.raised, in: RoundedRectangle(cornerRadius: 4))
                }
                Text(Self.machine).secondaryText(14).lineLimit(1)
            }
            Spacer(minLength: 12)
            next.frame(maxWidth: 430)
        }
    }

    private static let machine: String = {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var parts = ["macOS \(system.majorVersion).\(system.minorVersion)"]
        var size = 0
        if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 {
            var name = [UInt8](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 {
                parts.append(String(decoding: name.prefix { $0 != 0 }, as: UTF8.self))
            }
        }
        return parts.joined(separator: "  ·  ")
    }()

    private struct Step {
        let title, detail, button: String
        let screen: Destination
        var rescan = false
    }

    /// One suggestion at a time, always from the current state: analyze, review, clean and check the result.
    private var step: Step {
        if library.cleaning {
            return Step(
                title: "Enviando à Lixeira", detail: "\(Fmt.count(library.moveDone)) de \(Fmt.items(library.moveTotal))",
                button: "Acompanhar", screen: .cleanup)
        }
        if library.busy {
            return Step(
                title: "Análise em andamento", detail: Fmt.items(library.status.visited) + " examinados",
                button: "Acompanhar", screen: .storage)
        }
        if !library.report.isEmpty {
            return Step(
                title: "Limpeza concluída", detail: "Confira o que foi para a Lixeira ou desfaça o envio.",
                button: "Ver resultado", screen: .cleanup)
        }
        if library.canReview {
            if !library.selected.isEmpty {
                return Step(
                    title: "Seleção em revisão",
                    detail: Fmt.items(library.selected.count) + " · " + Fmt.bytes(library.selectedBytes),
                    button: "Continuar", screen: .cleanup)
            }
            if library.isStale() {
                return Step(
                    title: "A análise ficou antiga", detail: "Feita às \(Fmt.time(library.status.finished)).",
                    button: "Analisar de novo", screen: .storage, rescan: true)
            }
            if let ready = library.overview, ready.eligible > 0 {
                return Step(
                    title: "\(Fmt.bytes(ready.eligibleBytes)) para revisar",
                    detail: Fmt.items(ready.eligible) + ". Você escolhe o que sai.", button: "Revisar",
                    screen: .cleanup)
            }
            return Step(
                title: "Nada para revisar", detail: "A última análise não encontrou candidatos.",
                button: "Ver o disco", screen: .storage)
        }
        return Step(
            title: "Descubra o que ocupa espaço", detail: "A análise só lê. Nada é removido sem a sua revisão.",
            button: "Analisar disco", screen: .storage)
    }

    private var next: some View {
        let step = step
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(step.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(step.detail).secondaryText(12).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(step.button) {
                if step.rescan { library.scan() }
                router.go(step.screen)
            }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("next-step")
        }.monospacedDigit().padding(.horizontal, 16).padding(.vertical, 12).card()
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Destination.allCases) { screen in
                Button {
                    router.go(screen)
                } label: {
                    Label(
                        screen == .overview ? "Métricas" : screen.rawValue,
                        systemImage: screen == .overview ? "chart.bar.xaxis" : screen.symbol
                    )
                    .foregroundStyle(screen == .overview ? Ink.text : Ink.muted)
                    .padding(.horizontal, 20).frame(height: 44).contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if screen == .overview { Rectangle().fill(Ink.pink).frame(height: 2) }
                    }
                }.buttonStyle(.plain)
            }
            Spacer()
        }.padding(.horizontal, 24).background(alignment: .bottom) { Divider() }
    }

    private var cpu: some View {
        let sample = monitor.reading
        return MetricCard(
            symbol: "cpu", title: "Uso da CPU", value: sample?.cpu.map(Fmt.percent),
            caption: sample?.ticks == nil && sample != nil ? "Leitura indisponível" : "Aguardando amostras",
            accent: "Agora", subtitle: "todos os núcleos",
            action: {
                router.processByCPU = true
                router.go(.processes)
            }
        ) {
            if monitor.history.count > 1 {
                HistoryPlot(history: monitor.history).padding(.horizontal, -24)
            } else {
                BlankPlot(
                    icon: "waveform.path.ecg",
                    text: sample?.ticks == nil && sample != nil
                        ? "Tente atualizar a leitura" : "Coletando amostras")
            }
        }
    }

    private var ram: some View {
        let sample = monitor.reading
        let ratio = sample.flatMap { s in s.ram.map { Double($0) / Double(max(1, s.total)) } }
        return MetricCard(
            symbol: "memorychip", title: "Uso da RAM", value: ratio.map { Fmt.percent($0 * 100) },
            caption: sample == nil ? "Aguardando leitura" : "Leitura indisponível",
            accent: "Pressão", subtitle: monitor.pressure ?? "não informada",
            action: {
                router.processByCPU = false
                router.go(.processes)
            }
        ) {
            if let ratio, let sample, let used = sample.ram {
                GaugePlot(fraction: ratio, text: Fmt.bytes(used) + " / " + Fmt.bytes(sample.total))
            } else {
                BlankPlot(icon: "memorychip", text: "Sem leitura de memória")
            }
        }
    }

    private var cache: some View {
        let stale = library.isStale()
        let caption =
            library.busy
            ? "Análise em andamento"
            : library.status.cancelled
                ? "Análise cancelada"
                : (library.scope?.includes(library.home + "/Library/Caches") == true
                    ? "Cache inacessível" : "Ainda não analisado")
        return MetricCard(
            symbol: "trash", title: "Cache em disco", value: library.cacheTotal.map(Fmt.bytes),
            caption: caption,
            accent: stale ? "Desatualizado" : library.status.cachePartial ? "Parcial" : "Analisado",
            subtitle: Fmt.time(library.status.finished),
            action: {
                if library.cache != nil {
                    library.query.clearFilters()
                    library.query.category = .cache
                    router.go(.cleanup)
                } else {
                    router.go(.storage)
                }
            }
        ) {
            if let values = library.cache {
                VStack(spacing: 18) {
                    BarPlot(values: [values[0], values[1] + values[2]], colors: [Ink.coral, Ink.violet]).frame(
                        height: 44)
                    HStack(spacing: 10) {
                        legend("Revisável", values[0], Ink.coral)
                        legend("Protegido", values[1] + values[2], Ink.violet)
                    }
                }
            } else {
                BlankPlot(icon: "internaldrive", text: "Analise os caches do usuário")
            }
        }
    }

    private func legend(_ name: String, _ value: Int64, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(color).frame(width: 3, height: 44)
            Stat(title: name, value: Fmt.bytes(value))
        }
    }

    private var disk: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                TileIcon(symbol: "internaldrive")
                Text("Armazenamento").sectionTitle()
                Spacer()
                Text(Fmt.time(monitor.disk?.readAt)).secondaryText()
                Button("Explorar") { router.go(.storage) }.buttonStyle(ActionStyle())
            }
            if let volume = monitor.disk {
                BarPlot(
                    values: [volume.used - volume.purgeable, volume.purgeable, volume.free],
                    colors: [Ink.violet, Ink.sky, Ink.raised]
                ).frame(height: 16)
                VolumeStats(volume: volume)
            } else {
                Note(
                    monitor.diskAttempted
                        ? "Não foi possível consultar a capacidade do volume. Tente atualizar." : "Lendo o volume…"
                )
            }
        }.padding(24).card()
    }
}

/// The same capacity numbers wherever the volume appears. They always add up to the total.
struct VolumeStats: View {
    let volume: Volume
    var body: some View {
        HStack {
            Stat(title: "Usado", value: Fmt.bytes(volume.used - volume.purgeable), tint: Ink.violet)
            if volume.purgeable > 0 {
                Stat(title: "Liberável pelo macOS", value: Fmt.bytes(volume.purgeable), tint: Ink.sky)
                    .help("Espaço que o macOS pode liberar sozinho quando precisar. O Finder já o soma ao disponível.")
            }
            Stat(title: "Livre", value: Fmt.bytes(volume.free), tint: Ink.mint)
            Stat(title: "Capacidade", value: Fmt.bytes(volume.total))
        }
    }
}

private struct HeightKey: EnvironmentKey { static let defaultValue: CGFloat = 390 }
extension EnvironmentValues {
    fileprivate var metricHeight: CGFloat {
        get { self[HeightKey.self] }
        set { self[HeightKey.self] = newValue }
    }
}

private struct MetricCard<Content: View>: View {
    @Environment(\.metricHeight) private var height
    let symbol: String
    let title: String
    let value: String?
    let caption, accent, subtitle: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                TileIcon(symbol: symbol)
                Text(title).sectionTitle().lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 18)
            Text(value ?? "—").font(.system(size: 41, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            HStack(spacing: 4) {
                if value == nil {
                    Text(caption).foregroundStyle(Ink.muted)
                } else {
                    Text(accent).fontWeight(.semibold).foregroundStyle(Ink.mint)
                    Text(subtitle).foregroundStyle(Ink.muted)
                }
            }.font(.system(size: 12)).padding(.top, 6)
            Spacer(minLength: 16)
            content().frame(maxWidth: .infinity).frame(height: height * 0.305)
            Spacer(minLength: 16)
            Button(action: action) {
                HStack {
                    Text("Detalhes").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .frame(width: 32, height: 32).background(Ink.pink, in: RoundedRectangle(cornerRadius: 8))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Detalhes de " + title)
        }.padding(24).frame(maxWidth: .infinity).frame(height: height).card()
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

private struct BlankPlot: View {
    let icon, text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.title)
            Text(text).font(.callout).multilineTextAlignment(.center)
        }.foregroundStyle(Ink.muted)
    }
}

struct BarPlot: View {
    let values: [Int64]
    let colors: [Color]
    var body: some View {
        GeometryReader { geo in
            let total = values.reduce(0, +)
            let active = values.indices.filter { values[$0] > 0 }
            let width = max(0, geo.size.width - CGFloat(active.count - 1) * 6)
            HStack(spacing: 6) {
                ForEach(active, id: \.self) { i in
                    let part = width * CGFloat(values[i]) / CGFloat(total)
                    RoundedRectangle(cornerRadius: min(12, part / 2)).fill(colors[i]).frame(width: part)
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct HistoryPlot: View {
    let history: [Reading]
    var body: some View {
        let samples = history.compactMap { reading in
            reading.cpu.map { CGPoint(x: reading.id.timeIntervalSinceReferenceDate, y: $0) }
        }
        let top = max(20, samples.map(\.y).max() ?? 100)
        ZStack {
            HistoryCurve(samples: samples, top: top, filled: true)
                .fill(
                    LinearGradient(
                        colors: [Ink.coral.opacity(0.32), Ink.coral.opacity(0)], startPoint: .top, endPoint: .bottom))
            HistoryCurve(samples: samples, top: top, filled: false).stroke(Ink.coral, lineWidth: 2)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Histórico de CPU da sessão")
        .accessibilityAddTraits(.isImage)
    }
}

/// A curve through the samples that never goes above or below two neighbors, so it shows no value that was not read.
/// The dashboard draws with shapes: canvases and Swift Charts end the app on Macs with a virtual Intel GPU.
struct HistoryCurve: Shape {
    let samples: [CGPoint]
    let top: CGFloat
    let filled: Bool
    func path(in rect: CGRect) -> Path {
        guard let first = samples.first, let last = samples.last, last.x > first.x, top > 0 else { return Path() }
        let points = samples.map {
            CGPoint(
                x: rect.minX + rect.width * ($0.x - first.x) / (last.x - first.x),
                y: rect.maxY - rect.height * $0.y / top)
        }
        let slopes = zip(points, points.dropFirst()).map { a, b in b.x > a.x ? (b.y - a.y) / (b.x - a.x) : 0 }
        func tangent(_ i: Int) -> CGFloat {
            guard i > 0 else { return slopes[0] }
            guard i < slopes.count else { return slopes[slopes.count - 1] }
            let product = slopes[i - 1] * slopes[i]
            return product > 0 ? 2 * product / (slopes[i - 1] + slopes[i]) : 0
        }
        var path = Path()
        path.move(to: points[0])
        for i in slopes.indices {
            let a = points[i]
            let b = points[i + 1]
            let third = (b.x - a.x) / 3
            path.addCurve(
                to: b, control1: CGPoint(x: a.x + third, y: a.y + third * tangent(i)),
                control2: CGPoint(x: b.x - third, y: b.y - third * tangent(i + 1)))
        }
        if filled {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

private struct GaugeMarks: Shape {
    static let count = 24
    let range: Range<Int>
    func path(in rect: CGRect) -> Path {
        let radius = max(0, min(rect.width / 2, rect.height) - 4)
        let center = CGPoint(x: rect.midX, y: rect.maxY - 4)
        var path = Path()
        for i in range {
            let a = Double(i) * .pi / Double(Self.count - 1)
            func point(_ r: CGFloat) -> CGPoint {
                CGPoint(x: center.x - cos(a) * r, y: center.y - sin(a) * r)
            }
            path.move(to: point(radius * 0.71))
            path.addLine(to: point(radius * 0.98))
        }
        return path.strokedPath(StrokeStyle(lineWidth: radius * 0.085, lineCap: .round))
    }
}

private struct GaugePlot: View {
    let fraction: Double
    let text: String
    var body: some View {
        let count = GaugeMarks.count
        let filled = min(count, max(0, Int((fraction * Double(count)).rounded())))
        ZStack(alignment: .bottom) {
            GaugeMarks(range: filled..<count).fill(Ink.raised)
            GaugeMarks(range: 0..<filled).fill(Ink.violet)
            VStack(spacing: 6) {
                Text("Em uso").secondaryText(12)
                Text(text).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.72)
            }.frame(maxWidth: 142).padding(.bottom, 3)
        }
    }
}
