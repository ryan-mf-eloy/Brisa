import AppKit
import BrisaCore
import SwiftUI

extension SensorPart {
    /// The same color each subject has on the other screens.
    var color: Color {
        switch self {
        case .cpu, .chip: Ink.coral
        case .gpu: Ink.sky
        case .memory: Ink.violet
        case .storage: Ink.mint
        case .battery: Ink.gold
        case .power, .wireless, .enclosure: Ink.muted
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "display"
        case .chip: "cpu.fill"
        case .memory: "memorychip"
        case .storage: "internaldrive"
        case .battery: "battery.100"
        case .power: "bolt"
        case .wireless: "wifi"
        case .enclosure: "laptopcomputer"
        }
    }
}

extension HeatState {
    var color: Color {
        switch self {
        case .nominal: Ink.mint
        case .fair, .serious: Ink.gold
        case .critical: Ink.coral
        }
    }
}

struct TemperatureView: View {
    @Environment(HeatMonitor.self) private var heat
    @Environment(Router.self) private var router
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false

    /// The end of every scale on this screen, in °C.
    static let limit = 110.0

    var body: some View {
        @Bindable var router = router
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Temperature") {
                if heat.reading?.sample == true {
                    Chip("Test data", symbol: "testtube.2", tint: Ink.gold).accessibilityIdentifier("test-data")
                }
                if !router.everySensor { AskButton(topic: .heat) }
                if heat.main != nil {
                    if router.everySensor { SearchField(placeholder: "Search sensors") }
                    Segmented(label: "Unit", options: [(false, "°C"), (true, "°F")], selection: $fahrenheit)
                    Segmented(
                        label: "View", options: [(false, "Summary"), (true, "Sensors")],
                        selection: $router.everySensor)
                }
            }
            if let reading = heat.reading {
                if let main = heat.main {
                    if router.everySensor {
                        SensorList(reading: reading, log: heat.log, fahrenheit: fahrenheit)
                    } else {
                        HeatSummary(reading: reading, main: main, fahrenheit: fahrenheit)
                    }
                } else {
                    blind(reading)
                }
            } else {
                ProgressView("Reading sensors…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 28)
        .onChange(of: router.everySensor) { _, _ in router.search = "" }
    }

    /// No sensor answered, as in a virtual machine. The condition still comes from macOS.
    private func blind(_ reading: HeatReading) -> some View {
        EmptyPane(
            symbol: "thermometer.medium", title: "Heat: " + reading.state.name.lowercased(),
            text: "macOS says so. This Mac does not report the temperature of any known sensor.",
            tint: reading.state.color
        ) {
            if reading.state >= .serious { heavy }
        }
    }

    private var heavy: some View {
        Button("See what is running") {
            router.processByCPU = true
            router.go(.processes)
        }.buttonStyle(ActionStyle(primary: true))
    }
}

// MARK: Summary

private struct HeatSummary: View {
    @Environment(HeatMonitor.self) private var heat
    @Environment(Router.self) private var router
    let reading: HeatReading
    let main: SensorPart
    let fahrenheit: Bool
    @State private var pulse = 0
    @Environment(\.still) private var still

    var body: some View {
        GeometryReader { geo in
            let gauge = min(440, max(270, geo.size.height * 0.6))
            VStack(alignment: .leading, spacing: 28) {
                hero(CGSize(width: geo.size.width, height: gauge)).frame(height: gauge).padding(.top, 14)
                HStack(spacing: 16) {
                    HeatHistory(points: heat.log.points, parts: shown, fahrenheit: fahrenheit).entrance(1)
                    fans.frame(width: max(220, geo.size.width * 0.31)).entrance(2)
                }.frame(maxHeight: 240)
            }
        }
    }

    /// Up to three parts, from the one that heats the most to the one that heats the least.
    private var shown: [SensorPart] {
        let order: [SensorPart] = [main, .gpu, .storage, .battery, .memory, .enclosure, .power, .wireless]
        var seen = Set<SensorPart>()
        return Array(order.filter { reading.parts.contains($0) && seen.insert($0).inserted }.prefix(3))
    }

    private func text(_ celsius: Double?) -> String {
        celsius.map { Fmt.temperature($0, fahrenheit: fahrenheit) } ?? "—"
    }

    private func hero(_ size: CGSize) -> some View {
        let tracks = shown.map { part in
            let value = reading.typical(part)
            return WindTrack(
                id: part == .storage ? "Disk" : part.name, value: value.map { $0 / TemperatureView.limit },
                text: text(value), color: part.color, action: { router.everySensor = true })
        }
        let large = size.height > 340
        return ZStack(alignment: .topLeading) {
            WindGauge(tracks: tracks, lead: 188, pulse: pulse) {
                Button {
                    pulse += 1
                    Task { await heat.update() }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Ink.muted).rotationEffect(.degrees(Double(pulse) * 360))
                            .animation(still ? nil : .smooth(duration: 0.9), value: pulse)
                        Text(Fmt.time(reading.id)).font(Face.display(15)).monospacedDigit()
                    }.frame(width: 96, height: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Refresh").accessibilityLabel("Refresh readings")
            }
            VStack(alignment: .leading, spacing: 0) {
                RollingFigure(text(reading.typical(main)), size: large ? 66 : 54)
                HStack(spacing: 2) {
                    Text(detail).secondaryText(15).lineLimit(1)
                    InfoTip(
                        "The figure is the average of the sensors in the part. The hottest point is one spot of the chip: it jumps in heavy work and may pass 100 °C. macOS controls speed and fans by itself, so the best sign of a problem is the heat level below. The lines go from 0 to \(Fmt.temperature(TemperatureView.limit, fahrenheit: fahrenheit))."
                    )
                }.padding(.leading, 2)
                level.padding(.top, large ? 24 : 14)
            }
            .frame(width: max(240, size.width - size.height - 20), alignment: .leading)
            .padding(.top, large ? 10 : 0)
        }
    }

    /// The four levels of macOS, with the current one lit.
    private var level: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Heat").secondaryText(13)
                Text(reading.state.name).font(Face.text(14, .bold)).foregroundStyle(reading.state.color)
                if let limit = reading.speedLimit, limit < 100 {
                    Chip("CPU limited to \(limit)%", symbol: "tortoise.fill", tint: Ink.gold)
                }
            }.frame(height: 28)
            Meter(level: reading.state.rawValue + 1, of: HeatState.allCases.count, color: reading.state.color)
                .frame(width: 230).help(reading.state.guidance)
            if reading.state == .fair {
                Text(reading.state.guidance).secondaryText(13).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if reading.state >= .serious {
                Button("See what is running") {
                    router.processByCPU = true
                    router.go(.processes)
                }.buttonStyle(ActionStyle(primary: true)).padding(.top, 2)
            }
        }
    }

    private var detail: String {
        let count = reading.sensors.count { $0.label.part == main }
        guard count > 1, main.averaged, let hottest = reading.hottest(main) else { return main.name }
        return "\(main.name) average · hottest point \(text(hottest))"
    }

    private func fanCaption(_ limits: String?) -> String {
        if reading.fans.isEmpty { return "No fans reported" }
        let rank = reading.fans.count > 1 ? "fastest of \(reading.fans.count)" : nil
        return [rank, limits].compactMap { $0 }.joined(separator: " · ")
    }

    private var fans: some View {
        let fastest = reading.fans.max { $0.rpm < $1.rpm }
        let limits = fastest?.limits.map { "\(Fmt.count(Int($0.lowerBound))) to \(Fmt.rpm($0.upperBound))" }
        return Tile(
            title: "Fans", value: fastest.map { Fmt.rpm($0.rpm) } ?? "—",
            caption: fanCaption(limits),
            info: "Brisa only reads the speed. macOS controls the fans. Some MacBooks have none.",
            action: { router.everySensor = true }
        ) {
            VStack(spacing: 8) {
                ForEach(reading.fans.prefix(3)) { fan in
                    DotScale(value: fan.rpm / (fan.limits?.upperBound ?? max(1, fan.rpm)), color: Ink.text.opacity(0.85))
                }
            }
        }
    }
}

/// The last minutes in one scale for all the parts. Pointing at it shows the values of that moment.
private struct HeatHistory: View {
    let points: [HeatLog.Point]
    let parts: [SensorPart]
    let fahrenheit: Bool
    @State private var pointed: CGFloat?

    var body: some View {
        let moment = pointed.flatMap(nearest)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text(moment.map { Fmt.time($0.id) } ?? title).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
                    .monospacedDigit()
                Spacer(minLength: 8)
                ForEach(parts, id: \.self) { part in
                    HStack(spacing: 6) {
                        Circle().fill(part.color).frame(width: 8, height: 8)
                        Text(legend(part, moment)).secondaryText(12).monospacedDigit()
                    }
                }
            }.lineLimit(1).frame(height: 20)
            if points.count > 1 { plot(moment) } else { waiting }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    private func legend(_ part: SensorPart, _ moment: HeatLog.Point?) -> String {
        if let value = moment?.values[part] { return Fmt.temperature(value, fahrenheit: fahrenheit) }
        return part == .storage ? "Disk" : part.name
    }
    private var waiting: some View {
        Text("Collecting samples").secondaryText(12).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var title: String {
        guard let first = points.first, let last = points.last, last.id > first.id else { return "History" }
        let seconds = Int(last.id.timeIntervalSince(first.id).rounded())
        return "Last " + (seconds < 60 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded())) min")
    }

    private var start: CGFloat { CGFloat(points.first?.id.timeIntervalSinceReferenceDate ?? 0) }
    private var end: CGFloat { CGFloat(points.last?.id.timeIntervalSinceReferenceDate ?? 1) }

    private func nearest(_ part: CGFloat) -> HeatLog.Point? {
        let time = start + (end - start) * part
        return points.min {
            abs(CGFloat($0.id.timeIntervalSinceReferenceDate) - time)
                < abs(CGFloat($1.id.timeIntervalSinceReferenceDate) - time)
        }
    }

    private func plot(_ moment: HeatLog.Point?) -> some View {
        let values = points.flatMap { point in parts.compactMap { point.values[$0] } }
        // Round limits around the values, so that a steady temperature does not look like a jump.
        let coldest: Double = values.min() ?? 20
        let hottest: Double = values.max() ?? 60
        let low: Double = ((coldest - 4) / 5).rounded(.down) * 5
        let high: Double = max(low + 20, ((hottest + 4) / 5).rounded(.up) * 5)
        return HStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    ForEach(parts, id: \.self) { part in
                        let samples = points.compactMap { point in
                            point.values[part].map {
                                CGPoint(x: point.id.timeIntervalSinceReferenceDate, y: $0 - low)
                            }
                        }
                        HistoryCurve(samples: samples, top: CGFloat(high - low), filled: false, span: start...max(end, start))
                            .stroke(part.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    if let moment, end > start {
                        let time = CGFloat(moment.id.timeIntervalSinceReferenceDate)
                        let x: CGFloat = geo.size.width * (time - start) / (end - start)
                        Rectangle().fill(Ink.muted.opacity(0.5)).frame(width: 1).offset(x: x)
                        ForEach(parts, id: \.self) { part in
                            if let value = moment.values[part] {
                                let height = CGFloat((value - low) / (high - low))
                                Circle().fill(part.color).frame(width: 9, height: 9)
                                    .overlay(Circle().strokeBorder(Ink.panel, lineWidth: 1.5))
                                    .offset(x: x - 4.5, y: geo.size.height * (1 - height) - 4.5)
                            }
                        }
                    }
                }.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let point) = phase {
                            pointed = min(1, max(0, point.x / max(1, geo.size.width)))
                        } else {
                            pointed = nil
                        }
                    }
            }
            VStack(alignment: .trailing) {
                Text(Fmt.temperature(high, fahrenheit: fahrenheit))
                Spacer()
                Text(Fmt.temperature(low, fahrenheit: fahrenheit))
            }.secondaryText(11).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Temperature history")
        .accessibilityValue(
            parts.compactMap { part in
                points.last?.values[part].map { part.name + " " + Fmt.temperature($0, fahrenheit: fahrenheit) }
            }.joined(separator: ", ")
        ).accessibilityAddTraits(.isImage)
    }
}

// MARK: Every sensor

private struct SensorList: View {
    @Environment(HeatMonitor.self) private var heat
    @Environment(Router.self) private var router
    let reading: HeatReading
    let log: HeatLog
    let fahrenheit: Bool
    @State private var copied = false
    @State private var open = Set<SensorPart>()
    @Environment(\.still) private var still

    private var sensors: [Sensor] {
        guard !router.search.isEmpty else { return reading.sensors }
        return reading.sensors.filter { sensor in
            [sensor.label.name, sensor.label.key, sensor.label.part.name].contains {
                $0.localizedStandardContains(router.search)
            }
        }
    }

    /// Dots on every scale of temperature: 22 of them, up to 110 °C, make each one worth 5 °C.
    private static let dot = TemperatureView.limit / 22
    /// Recent chips have dozens of sensors in one part. Beyond this number only the first ones show.
    private static let many = 9
    private static let few = 6
    private struct PartGroup: Identifiable {
        let id: SensorPart
        let items: [Sensor]
    }

    private func text(_ celsius: Double) -> String { Fmt.temperature(celsius, fahrenheit: fahrenheit) }

    var body: some View {
        let sensors = sensors
        let groups = SensorPart.allCases.map { part in
            PartGroup(id: part, items: sensors.filter { $0.label.part == part })
        }
        let rest = groups.filter { $0.items.count < 3 }.flatMap(\.items)
        VStack(alignment: .leading, spacing: 14) {
            legend.padding(.top, 12)
            if sensors.isEmpty {
                EmptyPane(
                    symbol: "magnifyingglass", title: "Nothing found", text: "Search by name, code or part of the Mac.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(groups.filter { $0.items.count >= 3 }) { group in partCard(group.id, group.items) }
                        if !rest.isEmpty { restCard(rest) }
                        if router.search.isEmpty && !reading.fans.isEmpty { fanCard }
                    }
                }
            }
            footer
        }
    }

    /// How to read the dots, always in sight.
    private var legend: some View {
        HStack(spacing: 20) {
            key(Ink.text, "Now")
            key(Ink.text.opacity(0.36), "Highest since " + Fmt.time(log.since))
            key(Ink.raised, "Each dot is " + (fahrenheit ? Fmt.count(Int(Self.dot * 9 / 5)) + " °F" : Fmt.count(Int(Self.dot)) + " °C"))
            Spacer(minLength: 0)
        }.lineLimit(1).accessibilityElement(children: .combine)
    }
    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).secondaryText(12).monospacedDigit()
        }
    }

    // MARK: Groups

    /// The part as a whole first, then each sensor.
    private func partCard(_ part: SensorPart, _ items: [Sensor]) -> some View {
        let long = items.count > Self.many && router.search.isEmpty
        let shown = long && !open.contains(part) ? Array(items.prefix(Self.few)) : items
        let top = items.max { $0.celsius < $1.celsius }
        return VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                TileIcon(symbol: part.symbol, size: 42).foregroundStyle(part.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(part.name).sectionTitle().accessibilityAddTraits(.isHeader)
                    if let top {
                        Text("Hottest: \(top.label.name), \(text(top.celsius))").secondaryText(12).monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                // Beside the title, so that a long list closes without scrolling to its end.
                if long {
                    Button(open.contains(part) ? "Show less" : "Show all \(items.count)") {
                        withAnimation(still ? nil : Motion.flow) {
                            if open.contains(part) { open.remove(part) } else { open.insert(part) }
                        }
                    }.buttonStyle(LinkStyle()).padding(.trailing, 14)
                }
                if let typical = reading.typical(part) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Figure(text(typical), size: 30)
                        Text(part.averaged ? "average" : "hottest").secondaryText(11)
                    }.accessibilityElement(children: .combine)
                }
            }.lineLimit(1)
            grid { ForEach(shown) { cell($0) } }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    /// Parts with one or two sensors share a panel. The color and the name say what each one is.
    private func restCard(_ items: [Sensor]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Rest of the Mac").sectionTitle().accessibilityAddTraits(.isHeader)
            grid { ForEach(items) { cell($0, symbol: $0.label.part.symbol) } }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var fanCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Fans").sectionTitle().accessibilityAddTraits(.isHeader)
            grid {
                ForEach(reading.fans) { fan in
                    let range = log.extremes["fan:\(fan.id)"]
                    SensorCell(
                        name: fan.name, code: "", symbol: "fanblades", now: Fmt.rpm(fan.rpm),
                        low: range.map { Fmt.rpm($0.lowerBound) }, high: range.map { Fmt.rpm($0.upperBound) },
                        value: fan.limits.map { fan.rpm / $0.upperBound },
                        peak: fan.limits.flatMap { limits in range.map { $0.upperBound / limits.upperBound } },
                        color: Ink.text.opacity(0.85))
                }
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 250), spacing: 32, alignment: .leading)], alignment: .leading,
            spacing: 20, content: content)
    }

    private func cell(_ sensor: Sensor, symbol: String? = nil) -> some View {
        let range = log.extremes[sensor.id]
        return SensorCell(
            name: sensor.label.name, code: sensor.label.key, symbol: symbol, now: text(sensor.celsius),
            low: range.map { text($0.lowerBound) }, high: range.map { text($0.upperBound) },
            value: sensor.celsius / TemperatureView.limit, peak: range.map { $0.upperBound / TemperatureView.limit },
            color: sensor.label.part.color)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text("\(Fmt.count(reading.sensors.count)) sensors · since \(Fmt.time(log.since))")
                .secondaryText(12).monospacedDigit().lineLimit(1)
            InfoTip(
                "Apple does not document its sensors. The names follow public descriptions, and the code beside each one comes from the hardware. \(Fmt.count(reading.unknown)) values without a known meaning were left out. Readings pause while the window is hidden."
            )
            Spacer(minLength: 8)
            Button("Reset low and high") { heat.resetExtremes() }.buttonStyle(ActionStyle(quiet: true))
            Button(copied ? "Copied" : "Copy readings") { copy() }.buttonStyle(ActionStyle())
                .accessibilityIdentifier("copy-readings")
        }
    }

    /// A plain table for a spreadsheet or a message.
    private func copy() {
        var lines = [
            "Brisa · \(Fmt.date(reading.id)) \(Fmt.time(reading.id)) · heat \(reading.state.name.lowercased())",
            "Part\tSensor\tCode\tNow\tLow\tHigh",
        ]
        func add(_ part: String, _ name: String, _ key: String, _ now: Double, _ id: String, _ format: (Double) -> String) {
            let range = log.extremes[id]
            lines.append(
                [
                    part, name, key, format(now), range.map { format($0.lowerBound) } ?? "",
                    range.map { format($0.upperBound) } ?? "",
                ].joined(separator: "\t"))
        }
        for sensor in reading.sensors {
            add(sensor.label.part.name, sensor.label.name, sensor.label.key, sensor.celsius, sensor.id) {
                Fmt.temperature($0, fahrenheit: fahrenheit)
            }
        }
        for fan in reading.fans { add("Fans", fan.name, "", fan.rpm, "fan:\(fan.id)", Fmt.rpm) }
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// One sensor: its name, the value now, where it is on the scale and how far it went.
private struct SensorCell: View {
    let name, code: String
    let symbol: String?
    let now: String
    let low, high: String?
    let value, peak: Double?
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
                        .frame(width: 18)
                }
                Text(name).font(Face.text(13, .medium)).layoutPriority(1)
                Text(code).secondaryText(10)
                Spacer(minLength: 6)
                Text(now).font(Face.display(18)).monospacedDigit().fixedSize()
            }.lineLimit(1)
            if let value { DotScale(value: value, peak: peak, color: color) }
            HStack(spacing: 12) {
                limit("arrow.down", low)
                limit("arrow.up", high)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(code.isEmpty ? name : "\(name), code \(code)")
        .accessibilityValue(spoken)
        .accessibilityIdentifier("sensor-\(code.isEmpty ? name : code)")
    }
    private var spoken: String {
        var parts = [now]
        if let low { parts.append("low \(low)") }
        if let high { parts.append("high \(high)") }
        return parts.joined(separator: ", ")
    }
    private func limit(_ symbol: String, _ value: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.muted.opacity(0.8))
            Text(value ?? "—").secondaryText(11).monospacedDigit()
        }.lineLimit(1)
    }
}
