import AppKit
import BrisaCore
import SwiftUI

/// The battery and the disks: how much of each is left, and what macOS or the part itself says about it.
struct HealthView: View {
    @Environment(Health.self) private var health
    @Environment(Monitor.self) private var monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Health") {
                if health.reading?.sample == true {
                    Chip("Test data", symbol: "testtube.2", tint: Ink.gold).accessibilityIdentifier("test-data")
                }
                if let checked = health.checked {
                    Text("Read at " + Fmt.time(checked)).secondaryText(12).monospacedDigit()
                }
                InfoTip(
                    "Brisa asks macOS, only to read, when this screen opens and a few times a day. What a part does not report is not guessed. Once a day the capacity and the wear go to a small record on this Mac, to show how they change."
                )
            }
            if let reading = health.reading {
                GeometryReader { geo in
                    ScrollView {
                        content(reading, geo.size)
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else {
                ProgressView("Reading the battery and the disks…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 28)
        .task(id: monitor.visible) {
            if monitor.visible { await health.watch() }
        }
    }

    private func content(_ reading: HealthReading, _ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if let battery = reading.battery {
                // An ordinary laptop, with one disk and its past, fits in the first window without scrolling.
                let least: CGFloat = battery.judgement.step == nil ? 250 : 296
                let gauge = min(400, max(least, size.height * 0.48))
                BatteryHero(battery: battery, size: CGSize(width: size.width, height: gauge))
                    .frame(height: gauge).padding(.top, 14)
            } else {
                noBattery.padding(.top, 18)
            }
            cards(reading)
        }
    }

    /// What cannot wait comes first. Disks that say a lot stay together, and so do the ones that say little, because each
    /// line is as tall as its tallest card.
    private func ordered(_ drives: [Drive]) -> [Drive] {
        func urgent(_ group: [Drive]) -> [Drive] {
            group.filter { $0.judgement.verdict == .act } + group.filter { $0.judgement.verdict != .act }
        }
        let (long, short) = (urgent(drives.filter(\.speaks)), urgent(drives.filter { !$0.speaks }))
        return short.first?.judgement.verdict == .act && long.first?.judgement.verdict != .act ? short + long : long + short
    }

    private var noBattery: some View {
        HStack(spacing: 22) {
            WindRest(symbol: "powerplug", tint: Ink.muted).frame(width: 170, height: 84)
            VStack(alignment: .leading, spacing: 5) {
                Text("No battery").font(Face.display(21))
                Text("This Mac runs on wall power.").secondaryText(14)
            }.accessibilityElement(children: .combine).accessibilityIdentifier("no-battery")
        }.entrance(1)
    }

    /// Two by two, in rows of the same height. One alone takes the whole line.
    private func cards(_ reading: HealthReading) -> some View {
        let points = reading.battery == nil ? nil : health.log.capacity
        let drives = ordered(reading.drives)
        let count = drives.count + (points == nil ? 0 : 1)
        return VStack(spacing: 16) {
            ForEach(Array(stride(from: 0, to: count, by: 2)), id: \.self) { row in
                HStack(spacing: 16) {
                    ForEach(row..<min(row + 2, count), id: \.self) { index in
                        Group {
                            if index < drives.count {
                                DriveCard(drive: drives[index], log: health.log, wide: row + 1 == count)
                            } else if let points {
                                CapacityCard(points: points)
                            }
                        }.entrance(index + 2)
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            if reading.drives.isEmpty {
                Note("macOS did not list any disk.", symbol: "internaldrive").padding(20).card()
            }
        }
    }
}

/// Panes of System Settings where the next step is.
enum CarePane: String {
    case battery = "com.apple.Battery-Settings.extension"
    case backup = "com.apple.Time-Machine-Settings.extension"
    func open() {
        if let url = URL(string: "x-apple.systempreferences:" + rawValue) { NSWorkspace.shared.open(url) }
    }
}

// MARK: Battery

/// What is left of the battery, large, and the three numbers behind it as wind.
private struct BatteryHero: View {
    let battery: Battery
    let size: CGSize
    /// The gold of the battery, quieter. A see-through one would show where the pieces of the line overlap.
    private static let quiet = Color(hex: 0x9A8459)
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false

    var body: some View {
        let large = size.height > 330
        ZStack(alignment: .topLeading) {
            WindGauge(tracks: tracks, lead: 226) { charge }
            VStack(alignment: .leading, spacing: 0) {
                RollingFigure(battery.capacity.map { Fmt.percent(Double($0)) } ?? "—", size: large ? 66 : 54)
                    .accessibilityIdentifier("battery-capacity")
                HStack(spacing: 2) {
                    Text(caption).secondaryText(15).lineLimit(1)
                    InfoTip(about)
                }.padding(.leading, 2)
                condition.padding(.top, large ? 14 : 8)
                if let step = battery.judgement.step {
                    // The condition above already says that it needs service.
                    Text(battery.condition == .service ? step : battery.judgement.reason + " " + step).secondaryText(13).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520, alignment: .leading)
                        .padding(.top, 2).accessibilityIdentifier("battery-advice")
                }
                facts.padding(.top, 10)
            }
            .frame(width: max(240, size.width - size.height - 20), alignment: .leading)
            .padding(.top, large ? 6 : 0)
        }
    }

    private var caption: String {
        guard battery.capacity != nil else { return "macOS does not say its capacity" }
        return "of its capacity when new" + (battery.official ? "" : ", by the counters of the battery")
    }

    private var about: String {
        var text = "How much the battery holds now, compared with when it was new."
        text += battery.official
            ? " The number comes from macOS and is the one of System Settings › Battery."
            : " macOS did not give this number, so Brisa works it out from what the battery counts."
        if let full = battery.full, let design = battery.design {
            text += " The battery itself counts \(Fmt.count(full)) of \(Fmt.count(design)) mAh, which moves a little every day."
        }
        text += " A cycle is one full charge spent, even if it took several days."
        if let limit = battery.limit { text += " Apple makes this battery to keep 80% after \(Fmt.count(limit)) of them." }
        return text
    }

    private var tracks: [WindTrack] {
        let cycles = battery.cycles.map { Fmt.count($0) + (battery.limit.map { " of " + Fmt.count($0) } ?? "") }
        var share: Double?
        if let cycles = battery.cycles, let limit = battery.limit { share = Double(cycles) / Double(limit) }
        return [
            WindTrack(id: "Cycles", value: share, text: cycles ?? "—", color: Ink.muted),
            WindTrack(
                id: "Charge", value: battery.charge.map { Double($0) / 100 },
                text: battery.charge.map { Fmt.percent(Double($0)) } ?? "—", color: Self.quiet),
            WindTrack(
                id: "Capacity", value: battery.capacity.map { Double($0) / 100 },
                text: battery.capacity.map { Fmt.percent(Double($0)) } ?? "—", color: Ink.gold),
        ]
    }

    /// What the charge is doing now, in the middle of the turn.
    private var charge: some View {
        let symbol =
            switch battery.flow {
            case .charging: "bolt.fill"
            case .full: "battery.100"
            case .held: "powerplug"
            default: "battery.50"
            }
        return VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(battery.flow == .charging ? Ink.gold : Ink.muted).frame(height: 20)
            if let minutes = battery.minutes {
                Text(When.minutes(minutes)).font(Face.display(15)).monospacedDigit()
                Text(battery.flow == .charging ? "until full" : "left").secondaryText(11)
            } else {
                Text(battery.flow == .held ? "Not charging" : battery.flow?.name ?? "—").font(Face.text(12, .bold))
            }
        }.lineLimit(1).minimumScaleFactor(0.8).accessibilityElement(children: .combine)
    }

    private var condition: some View {
        let verdict = battery.judgement.verdict
        return HStack(spacing: 8) {
            Text("Condition").secondaryText(13)
            if let verdict {
                Image(systemName: verdict.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(verdict.color)
            }
            Text(battery.condition?.name ?? "Not reported").font(Face.text(14, .bold))
                .foregroundStyle(battery.condition == nil ? Ink.muted : verdict?.color ?? Ink.text)
                .accessibilityIdentifier("battery-condition")
            Button("System Settings") { CarePane.battery.open() }.buttonStyle(LinkStyle()).padding(.leading, 6)
                .help("Open Battery in System Settings")
        }.lineLimit(1).frame(height: 28)
    }

    /// Only what macOS gave.
    private var facts: some View {
        HStack(spacing: 8) {
            if let celsius = battery.celsius {
                Chip(Fmt.temperature(celsius, fahrenheit: fahrenheit), symbol: "thermometer.medium")
            }
            if battery.plugged {
                Chip(battery.watts.map { "\($0) W adapter" } ?? "Power adapter", symbol: "powerplug")
            }
            if let made = battery.made {
                Chip("Made " + When.month(made), symbol: "calendar")
                    .help("From the label of the battery, in a format that Apple does not document.")
            }
        }
    }
}

/// How the capacity changed since Brisa began to keep it.
private struct CapacityCard: View {
    let points: [HealthLog.Point]

    var body: some View {
        let first = points.first?.value ?? 0
        let last = points.last?.value ?? 0
        // Round limits around the values, so that one percent does not look like a fall.
        let low = max(0, ((points.map(\.value).min() ?? 0) - 3) / 10 * 10)
        let high = min(100, ((points.map(\.value).max() ?? 100) + 9) / 10 * 10)
        VStack(alignment: .leading, spacing: 0) {
            Text("Capacity since " + When.month(points.first?.date ?? Date())).font(Face.text(14, .medium))
                .foregroundStyle(Ink.muted).frame(height: 20)
            Figure(first == last ? "No change" : (last < first ? "−" : "+") + Fmt.percent(Double(abs(last - first))), size: 32)
                .padding(.top, 4)
            Text("From \(first)% to \(last)%").secondaryText(12).monospacedDigit().padding(.top, 1)
            Spacer(minLength: 14)
            HStack(spacing: 10) {
                HistoryCurve(
                    samples: points.map { CGPoint(x: Double($0.day), y: Double($0.value - low)) },
                    top: CGFloat(max(1, high - low)), filled: false
                ).stroke(Ink.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                VStack(alignment: .trailing) {
                    Text("\(high)%")
                    Spacer(minLength: 0)
                    Text("\(low)%")
                }.secondaryText(11).monospacedDigit()
            }.frame(minHeight: 70)
        }
        .lineLimit(1).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
        .accessibilityElement(children: .ignore).accessibilityLabel("Capacity of the battery over time")
        .accessibilityValue("From \(first)% to \(last)%").accessibilityIdentifier("capacity-history")
    }
}
