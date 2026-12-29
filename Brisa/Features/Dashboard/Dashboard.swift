import BrisaCore
import Charts
import SwiftUI

struct Dashboard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router

    var body: some View {
        GeometryReader { geo in
            let columns = geo.size.width >= 950 ? 3 : 2
            let w = (geo.size.width - CGFloat(columns + 1) * 24) / CGFloat(columns)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero.padding(.horizontal, 24).padding(.top, 12)
                    tabs.padding(.top, 30)
                    VStack(alignment: .leading, spacing: 23) {
                        HStack {
                            Text("Métricas").sectionTitle().accessibilityIdentifier("metrics-heading")
                            Spacer()
                            Button {
                                router.go(.storage)
                            } label: {
                                Label("Analisar disco", systemImage: "internaldrive")
                            }
                            .buttonStyle(ActionStyle())
                        }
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
                HStack(spacing: 12) {
                    Text("macOS " + String(ProcessInfo.processInfo.operatingSystemVersion.majorVersion))
                    Divider().frame(height: 16)
                    Button("Ver processos  ›") { router.go(.processes) }
                    Divider().frame(height: 16)
                    Button("Revisar arquivos  ›") { router.go(.cleanup) }
                }.buttonStyle(.plain).secondaryText(14)
            }
        }
    }
    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach([Destination.overview, .processes, .storage, .network]) { screen in
                Button {
                    router.go(screen)
                } label: {
                    Label(
                        screen == .overview ? "Métricas" : screen.rawValue,
                        systemImage: screen == .overview ? "chart.bar.xaxis" : screen.symbol
                    )
                    .foregroundStyle(screen == .overview ? Ink.text : Ink.muted)
                    .padding(.horizontal, 26).frame(height: 44).contentShape(Rectangle())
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
                Chart(monitor.history) { point in
                    if let value = point.cpu {
                        AreaMark(x: .value("Hora", point.id), y: .value("CPU", value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Ink.coral.opacity(0.32), Ink.coral.opacity(0)], startPoint: .top,
                                    endPoint: .bottom))
                        LineMark(x: .value("Hora", point.id), y: .value("CPU", value))
                            .interpolationMethod(.monotone).foregroundStyle(Ink.coral).lineStyle(
                                StrokeStyle(lineWidth: 2))
                    }
                }.chartXAxis(.hidden).chartYAxis(.hidden)
                    .chartYScale(domain: 0...max(20, monitor.history.compactMap(\.cpu).max() ?? 100))
                    .padding(.horizontal, -24).accessibilityLabel("Histórico de CPU da sessão")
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
        let stale = library.status.finished.map { Date().timeIntervalSince($0) >= 900 } ?? false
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
                    library.query = Query()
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
                BlankPlot(icon: "externaldrive.badge.magnifyingglass", text: "Analise os caches do usuário")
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
                BarPlot(values: [volume.used, volume.free], colors: [Ink.violet, Ink.raised]).frame(height: 16)
                HStack {
                    Stat(title: "Usado", value: Fmt.bytes(volume.used))
                    Stat(title: "Livre", value: Fmt.bytes(volume.free), tint: Ink.mint)
                    Stat(title: "Capacidade do volume", value: Fmt.bytes(volume.total))
                }
            } else {
                Note(
                    monitor.diskAttempted
                        ? "Não foi possível consultar a capacidade do volume. Tente atualizar." : "Lendo o volume…"
                )
            }
        }.padding(24).card()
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
        Canvas { context, size in
            let total = values.reduce(0, +)
            let active = values.indices.filter { values[$0] > 0 }
            guard total > 0 else { return }
            let width = size.width - CGFloat(active.count - 1) * 6
            var x: CGFloat = 0
            for i in active {
                let w = max(0, width) * CGFloat(values[i]) / CGFloat(total)
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: min(12, w / 2)), with: .color(colors[i]))
                x += w + 6
            }
        }.accessibilityHidden(true)
    }
}

private struct GaugePlot: View {
    let fraction: Double
    let text: String
    var body: some View {
        ZStack(alignment: .bottom) {
            Canvas { context, size in
                let radius = min(size.width / 2, size.height) - 4
                let center = CGPoint(x: size.width / 2, y: size.height - 4)
                let count = 24
                for i in 0..<count {
                    let a = Double(i) * .pi / Double(count - 1)
                    func point(_ r: CGFloat) -> CGPoint {
                        CGPoint(x: center.x - cos(a) * r, y: center.y - sin(a) * r)
                    }
                    var path = Path()
                    path.move(to: point(radius * 0.71))
                    path.addLine(to: point(radius * 0.98))
                    let filled = Double(i) < (fraction * Double(count)).rounded()
                    context.stroke(
                        path, with: .color(filled ? Ink.violet : Ink.raised),
                        style: StrokeStyle(lineWidth: radius * 0.085, lineCap: .round))
                }
            }
            VStack(spacing: 6) {
                Text("Em uso").secondaryText(12)
                Text(text).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.72)
            }.frame(maxWidth: 142).padding(.bottom, 3)
        }
    }
}
