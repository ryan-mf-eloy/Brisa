import BrisaCore
import SwiftUI

struct Dashboard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router
    @Environment(HeatMonitor.self) private var heat
    @AppStorage("fahrenheit") private var fahrenheit = false

    var body: some View {
        GeometryReader { geo in
            // Everything fits without scrolling from the minimum size of the window. The gauge takes the larger part.
            let free = geo.size.height - 40 - 28 - 28
            let gauge = min(440, max(280, free * 0.6))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header.frame(height: 40)
                    hero(CGSize(width: geo.size.width - 64, height: gauge)).frame(height: gauge)
                    HStack(spacing: 16) {
                        cpu
                        ram
                        cache
                    }.frame(height: min(260, max(172, free - gauge))).padding(.top, 28)
                }.padding(.horizontal, 32).padding(.bottom, 28)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Meu Mac").font(.system(size: 14, weight: .semibold)).accessibilityIdentifier("metrics-heading")
            Text(Self.machine).secondaryText().lineLimit(1)
            Spacer(minLength: 12)
            temperature
        }
    }

    /// Only when there is something to say: a value, or a condition that is not normal.
    private var warmth: String? {
        guard let reading = heat.reading else { return nil }
        var parts = [String]()
        if let main = heat.main, let value = reading.hottest(main) {
            parts.append(Fmt.temperature(value, fahrenheit: fahrenheit))
        }
        if reading.state != .nominal { parts.append("temperatura " + reading.state.name.lowercased()) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder private var temperature: some View {
        if let warmth {
            Button {
                router.go(.temperature)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "thermometer.medium").foregroundStyle(heat.reading?.state.color ?? Ink.muted)
                    Text(warmth).monospacedDigit()
                }
            }.buttonStyle(ActionStyle(quiet: true)).padding(.trailing, -10)
                .accessibilityLabel("Temperatura, " + warmth)
        }
    }

    // MARK: Hero

    private func hero(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            WindGauge(tracks: tracks) { clock }
            VStack(alignment: .leading, spacing: 0) {
                if let volume = monitor.disk {
                    Figure(Fmt.bytes(volume.free), size: size.height > 340 ? 62 : 50)
                    Text(capacity(volume)).secondaryText(14).lineLimit(1).padding(.leading, 2)
                        .help("Liberável é o espaço que o macOS pode recuperar sozinho quando precisar.")
                } else {
                    Figure("—", size: size.height > 340 ? 62 : 50)
                    Text(monitor.diskAttempted ? "Capacidade do disco indisponível" : "Lendo o disco…").secondaryText(14)
                }
                next.padding(.top, size.height > 340 ? 26 : 16)
            }
            // Ends before the outer line of the drawing.
            .frame(width: max(240, size.width - size.height - 20), alignment: .leading)
            .padding(.top, size.height > 340 ? 14 : 2)
        }
    }

    private func capacity(_ volume: Volume) -> String {
        "livres de " + Fmt.bytes(volume.total)
            + (volume.purgeable > 0 ? " · mais " + Fmt.bytes(volume.purgeable) + " liberáveis" : "")
    }

    private var tracks: [WindTrack] {
        let sample = monitor.reading
        let ram = sample.flatMap { s in s.ram.map { Double($0) / Double(max(1, s.total)) } }
        let disk = monitor.disk.map { Double($0.used) / Double(max(1, $0.total)) }
        func track(_ name: String, _ value: Double?, _ color: Color, _ go: @escaping () -> Void) -> WindTrack {
            WindTrack(
                id: name, value: value, text: value.map { Fmt.percent($0 * 100) } ?? "—", color: color, action: go)
        }
        return [
            track("CPU", sample?.cpu.map { $0 / 100 }, Ink.coral) { processes(byCPU: true) },
            track("Memória", ram, Ink.violet) { processes(byCPU: false) },
            track("Disco", disk, Ink.mint) { router.go(.storage) },
        ]
    }

    /// Time of the numbers around it. A click reads them again.
    private var clock: some View {
        Button {
            Task { await monitor.update() }
        } label: {
            VStack(spacing: 2) {
                Text("leitura").secondaryText(11)
                Text(monitor.reading.map { Fmt.time($0.id) } ?? "—")
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
            }.frame(width: 96, height: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Atualizar leituras").accessibilityLabel("Atualizar leituras")
            .accessibilityValue(Fmt.time(monitor.reading?.id))
    }

    private func processes(byCPU: Bool) {
        router.processByCPU = byCPU
        router.go(.processes)
    }

    private static let machine: String = {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var parts = ["macOS \(system.majorVersion).\(system.minorVersion)"]
        var size = 0
        if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 {
            var name = [UInt8](repeating: 0, count: size)
            if sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 {
                // Intel names carry marks and a clock that do not fit: "Intel(R) Core(TM) i7-8700B CPU @ 3.20GHz".
                let full = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
                    .replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "")
                parts.append(full.components(separatedBy: " CPU @").first ?? full)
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
        return HStack(spacing: 16) {
            Button(step.button) {
                if step.rescan { library.scan() }
                router.go(step.screen)
            }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("next-step")
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(step.detail).secondaryText(12).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.monospacedDigit()
        }
    }

    // MARK: Tiles

    private var cpu: some View {
        let values = monitor.history.compactMap(\.cpu)
        let sample = monitor.reading
        let missing = sample != nil && sample?.ticks == nil
        return Tile(
            title: "Processador",
            value: values.count > 1 ? Fmt.percent(values.reduce(0, +) / Double(values.count)) : "—",
            caption: values.count > 1
                ? "média em \(span) · pico \(Fmt.percent(values.max() ?? 0))"
                : missing ? "Leitura indisponível" : "Coletando amostras",
            action: { processes(byCPU: true) }
        ) {
            if values.count > 1 { HistoryPlot(history: monitor.history).padding([.horizontal, .bottom], -20) }
        }
    }

    /// Time covered by the chart. It grows up to five minutes.
    private var span: String {
        guard let first = monitor.history.first, let last = monitor.history.last else { return "" }
        let seconds = Int(last.id.timeIntervalSince(first.id).rounded())
        return seconds < 60 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded())) min"
    }

    private var ram: some View {
        let sample = monitor.reading
        let used = sample?.ram
        let total = sample?.total ?? 0
        return Tile(
            title: "Memória", value: used.map(Fmt.bytes) ?? "—",
            caption: used != nil
                ? "de \(Fmt.bytes(total)) · pressão \(monitor.pressure?.lowercased() ?? "não informada")"
                : sample == nil ? "Aguardando leitura" : "Leitura indisponível",
            info: "Estimativa da memória em uso por apps e pelo sistema. A pressão vem do macOS e é o melhor sinal de falta de memória. RAM ocupada, sozinha, não indica um problema.",
            action: { processes(byCPU: false) }
        ) {
            Marks(fraction: used.map { Double($0) / Double(max(1, total)) } ?? 0)
        }
    }

    private var cache: some View {
        let values = library.cache
        let ready = values.map { $0[0] } ?? 0
        let caption: String =
            if library.busy {
                "Análise em andamento"
            } else if library.status.cancelled {
                "Análise cancelada"
            } else if values != nil {
                "\(Fmt.bytes(ready)) para revisar"
                    + (library.isStale() ? " · desatualizado" : library.status.cachePartial ? " · parcial" : "")
            } else if library.scope?.includes(library.home + "/Library/Caches") == true {
                "Cache inacessível"
            } else {
                "Ainda não analisado"
            }
        return Tile(
            title: "Cache em disco", value: library.cacheTotal.map(Fmt.bytes) ?? "—", caption: caption,
            info: "Espaço ocupado no disco pelos caches do usuário. A parte cinza é protegida e não entra na limpeza.",
            action: {
                if values != nil {
                    library.query.clearFilters()
                    library.query.category = .cache
                    router.go(.cleanup)
                } else {
                    router.go(.storage)
                }
            }
        ) {
            BarPlot(
                values: values.map { [$0[0], $0[1] + $0[2]] } ?? [], colors: [Ink.pink, Ink.raised]
            ).frame(height: 10)
        }
    }
}

/// The same capacity numbers wherever the volume appears. They always add up to the total.
struct VolumeStats: View {
    let volume: Volume
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BarPlot(
                values: [volume.used - volume.purgeable, volume.purgeable, volume.free],
                colors: [Ink.mint, Ink.mint.opacity(0.45), Ink.track]
            ).frame(height: 12)
            HStack(alignment: .top, spacing: 36) {
                Stat(title: "Usado", value: Fmt.bytes(volume.used - volume.purgeable), tint: Ink.mint)
                if volume.purgeable > 0 {
                    Stat(
                        title: "Liberável pelo macOS", value: Fmt.bytes(volume.purgeable), tint: Ink.mint.opacity(0.45)
                    )
                    .help("Espaço que o macOS pode liberar sozinho quando precisar. O Finder já o soma ao disponível.")
                }
                Stat(title: "Livre", value: Fmt.bytes(volume.free), tint: Ink.raised)
                Spacer(minLength: 0)
                Stat(title: "Capacidade", value: Fmt.bytes(volume.total))
            }
        }
    }
}

/// One quiet panel per subject: name, figure, a line of context and a small drawing at the bottom.
struct Tile<Content: View>: View {
    let title, value, caption: String
    var info: String?
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovering = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Text(title).secondaryText()
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Ink.muted).opacity(hovering ? 1 : 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Detalhes de " + title)
                Spacer(minLength: 0)
                if let info { InfoTip(info).padding(.trailing, -6) }
            }.frame(height: 20)
            Figure(value, size: 28).padding(.top, 6)
            Text(caption).secondaryText(12).lineLimit(1).minimumScaleFactor(0.85).monospacedDigit().padding(.top, 1)
            Spacer(minLength: 12)
            content().frame(maxWidth: .infinity, maxHeight: 96, alignment: .bottom)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.text.opacity(hovering ? 0.03 : 0)).card()
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle()).onTapGesture(perform: action).onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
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
                        colors: [Ink.coral.opacity(0.28), Ink.coral.opacity(0.03)], startPoint: .top,
                        endPoint: .bottom))
            HistoryCurve(samples: samples, top: top, filled: false)
                .stroke(Ink.coral, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore).accessibilityLabel("Histórico de CPU da sessão")
        .accessibilityAddTraits(.isImage)
    }
}

/// Part of the memory in use, in marks that follow the line caps of the logo.
private struct Marks: View {
    static let count = 24
    let fraction: Double
    var body: some View {
        let filled = min(Self.count, max(0, Int((fraction * Double(Self.count)).rounded())))
        GeometryReader { geo in
            let slot = geo.size.width / (CGFloat(Self.count) - 0.45)
            HStack(spacing: slot * 0.45) {
                ForEach(0..<Self.count, id: \.self) { index in
                    Capsule().fill(index < filled ? Ink.violet : Ink.raised).frame(width: slot * 0.55)
                }
            }
        }.frame(height: 26).accessibilityHidden(true)
    }
}
