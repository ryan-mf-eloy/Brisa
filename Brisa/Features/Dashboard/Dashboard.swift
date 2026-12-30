import BrisaCore
import SwiftUI

struct Dashboard: View {
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router
    @Environment(HeatMonitor.self) private var heat
    @Environment(Permissions.self) private var permissions
    @Environment(Health.self) private var health
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false
    @AppStorage(Permissions.quiet) private var quiet = false
    @State private var pulse = 0
    @Environment(\.still) private var still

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
                        cpu.entrance(2)
                        ram.entrance(3)
                        cache.entrance(4)
                    }.frame(height: min(260, max(172, free - gauge))).padding(.top, 28)
                }.padding(.horizontal, 32).padding(.bottom, 28)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("This Mac").strongText(14).accessibilityIdentifier("metrics-heading")
            Text(Machine.system + "  ·  " + Machine.chip).secondaryText().lineLimit(1)
            Spacer(minLength: 12)
            if permissions.missing && !quiet {
                Button {
                    router.permissions = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.raised").foregroundStyle(Ink.gold)
                        Text("Give more access")
                    }
                }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("missing-permissions")
            }
            if health.reading?.sample == true {
                Chip("Test data", symbol: "testtube.2", tint: Ink.gold).accessibilityIdentifier("test-data")
            }
            condition
            temperature
        }.task { await health.refresh() }
    }

    /// The first of these that is true: a part that needs attention, how much the battery still holds, or the life left in
    /// the disk of a Mac without one. Nothing when the parts say nothing.
    private var vital: String? {
        if let worst = health.worst, worst > .good {
            // A disk may take the files with it, so it speaks before the battery.
            if health.drives.contains(where: { $0.judgement.verdict == worst }) {
                return worst == .act ? "A disk needs attention" : "Keep an eye on a disk"
            }
            return worst == .act ? "Battery needs service" : "Worn battery"
        }
        if let capacity = health.battery?.capacity { return "Battery health \(capacity)%" }
        return health.drives.lazy.compactMap(\.life).first.map { "Disk life \($0)%" }
    }

    @ViewBuilder private var condition: some View {
        if let vital {
            Button {
                router.go(.health)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "heart").foregroundStyle(health.worst?.color ?? Ink.muted)
                    Text(vital).monospacedDigit()
                }
            }.buttonStyle(ActionStyle(quiet: true)).padding(.trailing, warmth == nil ? -10 : -6)
                .accessibilityLabel("Health, " + vital).accessibilityIdentifier("overview-health")
        }
    }

    /// Only when there is something to say: a value, or a condition that is not normal.
    private var warmth: String? {
        guard let reading = heat.reading else { return nil }
        var parts = [String]()
        if let main = heat.main, let value = reading.typical(main) {
            parts.append(Fmt.temperature(value, fahrenheit: fahrenheit))
        }
        if reading.state != .nominal { parts.append(reading.state.name.lowercased() + " heat") }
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
                .accessibilityLabel("Temperature, " + warmth)
        }
    }

    // MARK: Hero

    private func hero(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            WindGauge(tracks: tracks, pulse: pulse) { clock }
            VStack(alignment: .leading, spacing: 0) {
                if let volume = monitor.disk {
                    RollingFigure(Fmt.bytes(volume.free), size: size.height > 340 ? 62 : 50)
                    Text("free of " + Fmt.bytes(volume.total)).secondaryText(15).lineLimit(1).padding(.leading, 2)
                } else {
                    Figure("—", size: size.height > 340 ? 62 : 50)
                    Text(monitor.diskAttempted ? "Disk capacity unavailable" : "Reading the disk…").secondaryText(15)
                }
                next.padding(.top, size.height > 340 ? 26 : 16)
            }
            // Ends before the outer line of the drawing.
            .frame(width: max(240, size.width - size.height - 20), alignment: .leading)
            .padding(.top, size.height > 340 ? 14 : 2)
        }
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
            track("Memory", ram, Ink.violet) { processes(byCPU: false) },
            track("Disk", disk, Ink.mint) { router.go(.storage) },
        ]
    }

    /// Time of the numbers around it. A click reads them again.
    private var clock: some View {
        Button {
            pulse += 1
            Task {
                await monitor.update()
                await heat.update()
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Ink.muted).rotationEffect(.degrees(Double(pulse) * 360))
                    .animation(still ? nil : .smooth(duration: 0.9), value: pulse)
                Text(monitor.reading.map { Fmt.time($0.id) } ?? "—").font(Face.display(15)).monospacedDigit()
            }.frame(width: 96, height: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Refresh").accessibilityLabel("Refresh readings")
            .accessibilityValue(Fmt.time(monitor.reading?.id))
    }

    private func processes(byCPU: Bool) {
        router.processByCPU = byCPU
        router.go(.processes)
    }

    private struct Step {
        let title, detail, button: String
        let screen: Destination
        var rescan = false
    }

    /// One suggestion at a time, always from the current state: scan, review, clean and check the result.
    private var step: Step {
        if library.cleaning {
            return Step(
                title: "Moving to Trash", detail: "\(Fmt.count(library.moveDone)) of \(Fmt.items(library.moveTotal))",
                button: "Follow", screen: .cleanup)
        }
        if library.busy {
            return Step(
                title: "Scanning", detail: Fmt.items(library.status.visited), button: "Follow", screen: .cleanup)
        }
        if !library.report.isEmpty {
            return Step(
                title: "Cleanup finished", detail: "Check it or undo", button: "See result", screen: .cleanup)
        }
        // Also without a scan, because a search by name chooses too.
        if !library.selected.isEmpty {
            return Step(
                title: Fmt.items(library.selected.count) + " selected", detail: Fmt.bytes(library.selectedBytes),
                button: "Continue", screen: .cleanup)
        }
        if library.canReview {
            if library.isStale() {
                return Step(
                    title: "The scan is out of date", detail: "From " + Fmt.time(library.status.finished),
                    button: "Scan again", screen: .cleanup, rescan: true)
            }
            if let ready = library.tiers[.recommended]?[.all], ready.count > 0 {
                return Step(
                    title: Fmt.bytes(ready.bytes) + " recommended", detail: "Caches that apps create again",
                    button: "Review", screen: .cleanup)
            }
            if let ready = library.overview, ready.eligible > 0 {
                return Step(
                    title: Fmt.bytes(ready.eligibleBytes) + " to check", detail: Fmt.items(ready.eligible),
                    button: "Review", screen: .cleanup)
            }
            return Step(title: "All clear", detail: "Nothing to review", button: "See storage", screen: .storage)
        }
        return Step(title: "Find what can go", detail: "Read only", button: "Find", screen: .cleanup)
    }

    private var next: some View {
        let step = step
        return HStack(spacing: 16) {
            Button(step.button) {
                if step.rescan { library.scan() }
                router.go(step.screen)
            }.buttonStyle(ActionStyle(primary: true)).accessibilityIdentifier("next-step")
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).strongText(14).lineLimit(1).minimumScaleFactor(0.85)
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
            title: "Processor",
            value: values.count > 1 ? Fmt.percent(values.reduce(0, +) / Double(values.count)) : "—",
            caption: values.count > 1
                ? "average of \(span) · peak \(Fmt.percent(values.max() ?? 0))"
                : missing ? "Unavailable" : "Collecting samples",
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
            title: "Memory", value: used.map(Fmt.bytes) ?? "—",
            caption: used != nil
                ? "of \(Fmt.bytes(total)) · \(monitor.pressure?.lowercased() ?? "unknown") pressure"
                : sample == nil ? "Reading…" : "Unavailable",
            info: "An estimate. Pressure comes from macOS and is the best sign of a lack of memory. A full RAM alone is not a problem.",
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
                "Scanning"
            } else if library.status.cancelled {
                "Scan cancelled"
            } else if values != nil {
                "\(Fmt.bytes(ready)) to review"
                    + (library.isStale() ? " · out of date" : library.status.cachePartial ? " · partial" : "")
            } else if library.scope?.includes(library.home + "/Library/Caches") == true {
                "Not accessible"
            } else {
                "Not scanned yet"
            }
        return Tile(
            title: "Cache", value: library.cacheTotal.map(Fmt.bytes) ?? "—", caption: caption,
            info: "Files that apps can create again. The gray part is protected and never goes to cleanup.",
            action: {
                if values != nil {
                    library.query.clearFilters()
                    library.query.tier = .recommended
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
                Stat(title: "Used", value: Fmt.bytes(volume.used - volume.purgeable), tint: Ink.mint)
                if volume.purgeable > 0 {
                    Stat(
                        title: "Reclaimable", value: Fmt.bytes(volume.purgeable), tint: Ink.mint.opacity(0.45)
                    )
                    .help("macOS can free this space by itself. The Finder already counts it as available.")
                }
                Stat(title: "Free", value: Fmt.bytes(volume.free), tint: Ink.raised)
                Spacer(minLength: 0)
                Stat(title: "Capacity", value: Fmt.bytes(volume.total))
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
    @Environment(\.still) private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Button(action: action) {
                    HStack(spacing: 6) {
                        Text(title).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Ink.muted).opacity(hovering ? 1 : 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(title + " details")
                Spacer(minLength: 0)
                if let info { InfoTip(info).padding(.trailing, -6) }
            }.frame(height: 20)
            RollingFigure(value, size: 32).padding(.top, 4)
            Text(caption).secondaryText(12).lineLimit(1).minimumScaleFactor(0.85).monospacedDigit().padding(.top, 1)
            Spacer(minLength: 12)
            content().frame(maxWidth: .infinity, maxHeight: 96, alignment: .bottom)
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.text.opacity(hovering ? 0.03 : 0)).card()
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .scaleEffect(hovering && !still ? 1.012 : 1)
        .contentShape(Rectangle()).onTapGesture(perform: action).onHover { hovering = $0 }
        .animation(still ? nil : Motion.touch, value: hovering)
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
        .accessibilityElement(children: .ignore).accessibilityLabel("Processor history")
        .accessibilityAddTraits(.isImage)
    }
}

/// Part of the memory in use, in marks that follow the line caps of the logo.
private struct Marks: View {
    static let count = 24
    let fraction: Double
    @Environment(\.still) private var still
    var body: some View {
        let filled = min(Self.count, max(0, Int((fraction * Double(Self.count)).rounded())))
        GeometryReader { geo in
            let slot = geo.size.width / (CGFloat(Self.count) - 0.45)
            HStack(spacing: slot * 0.45) {
                ForEach(0..<Self.count, id: \.self) { index in
                    Capsule().fill(index < filled ? Ink.violet : Ink.raised).frame(width: slot * 0.55)
                        .animation(still ? nil : .smooth(duration: 0.3).delay(Double(index) * 0.018), value: filled)
                }
            }
        }.frame(height: 26).accessibilityHidden(true)
    }
}
