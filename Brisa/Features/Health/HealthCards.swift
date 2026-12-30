import BrisaCore
import SwiftUI

extension Verdict {
    var color: Color {
        switch self {
        case .good: Ink.mint
        case .watch: Ink.gold
        case .act: Ink.coral
        }
    }
    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .watch: "eye.fill"
        case .act: "exclamationmark.triangle.fill"
        }
    }
    /// Color is never the only sign.
    var name: String {
        switch self {
        case .good: "Good"
        case .watch: "Keep an eye on it"
        case .act: "Act now"
        }
    }
}

enum When {
    static func minutes(_ value: Int) -> String {
        value < 60 ? "\(value) min" : "\(value / 60) h" + (value % 60 == 0 ? "" : " \(value % 60) min")
    }
    static func month(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Fmt.locale).month(.abbreviated).year())
    }
}

/// One physical disk: what it is, how much of its life is left and what it counts about itself.
struct DriveCard: View {
    let drive: Drive
    let log: HealthLog
    /// Alone in its line.
    let wide: Bool
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false

    var body: some View {
        let judgement = drive.judgement
        VStack(alignment: .leading, spacing: 16) {
            header(judgement)
            if let life = drive.life { scale(life) }
            advice(judgement)
            if drive.speaks { terms }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
        .accessibilityElement(children: .contain).accessibilityIdentifier("drive-" + drive.id)
    }

    private func header(_ judgement: Judgement) -> some View {
        HStack(alignment: .top, spacing: 14) {
            TileIcon(symbol: drive.inside ? "internaldrive" : "externaldrive", size: 42).foregroundStyle(Ink.mint)
            VStack(alignment: .leading, spacing: 3) {
                Text(drive.volumes.isEmpty ? drive.model : drive.volumes.joined(separator: ", ")).sectionTitle()
                    .accessibilityAddTraits(.isHeader)
                Text([drive.kind.name, Fmt.bytes(drive.size), drive.place].joined(separator: " · ")).secondaryText(12)
                if !drive.volumes.isEmpty { Text(drive.model).secondaryText(12) }
            }.truncationMode(.tail).help(drive.model)
            Spacer(minLength: 8)
            if let life = drive.life {
                VStack(alignment: .trailing, spacing: 0) {
                    RollingFigure(Fmt.percent(Double(life)), size: 30)
                    Text("life left").secondaryText(11)
                }.accessibilityElement(children: .combine).fixedSize()
            } else {
                Text(judgement.verdict?.name ?? "Not reported").font(Face.text(13, .bold))
                    .foregroundStyle(judgement.verdict?.color ?? Ink.muted).fixedSize().frame(height: 22)
            }
        }.lineLimit(1)
    }

    /// One dot is two percent, or one in a wide card. The faint ones were still there when the record began.
    private func scale(_ life: Int) -> some View {
        let first = log.life(drive.key)?.first
        return VStack(alignment: .leading, spacing: 7) {
            DotScale(
                value: Double(life) / 100, peak: first.map { Double($0.value) / 100 }, count: wide ? 100 : 50,
                color: life <= 100 - Drive.late ? Ink.gold : Ink.mint)
            if let first, first.value != life {
                Text("\(first.value)% in " + When.month(first.date)).secondaryText(11).monospacedDigit()
            }
        }
    }

    private func advice(_ judgement: Judgement) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: judgement.verdict?.symbol ?? "info.circle").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(judgement.verdict?.color ?? Ink.muted).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(judgement.reason).font(Face.text(13, .medium))
                if let step = judgement.step { Text(step).secondaryText(13) }
                if judgement.step != nil, judgement.verdict != nil {
                    Button("Backup settings") { CarePane.backup.open() }.buttonStyle(LinkStyle()).padding(.top, 2)
                        .help("Open Time Machine in System Settings")
                }
            }.fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .contain)
    }

    private var terms: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading), count: wide ? 6 : 3),
            alignment: .leading, spacing: 14
        ) {
            Term(
                name: "Written", value: drive.written.map(Fmt.bytes), note: log.pace(drive.key).map { Fmt.bytes($0) + " a day" },
                about: "Everything written to the disk since it was new. Writing is what wears an SSD out. Reading does not. By day, it is the average of the last month in the record of Brisa.")
            Term(
                name: "Temperature", value: drive.celsius.map { Fmt.temperature($0, fahrenheit: fahrenheit) },
                about: "Measured by the disk itself. Most are made to work up to \(Fmt.temperature(70, fahrenheit: fahrenheit)), and slow down by themselves before that.")
            Term(
                name: "Hours on", value: drive.hours.map(Fmt.count),
                about: "Time the disk was working. The disks of Apple rest between one use and the next, so they count much less than the hours of the Mac.")
            Term(
                name: "Spare", value: drive.spare.map { Fmt.percent(Double($0)) },
                about: "Extra blocks that take the place of the ones that wear out. It starts at 100%"
                    + (drive.floor.map { ", and the maker asks for attention below \($0)%." } ?? "."))
            Term(
                name: "Errors", value: drive.errors.map(Fmt.count),
                about: "Times that the disk could not give back what was stored, not even after correcting it. It should be zero.")
            Term(
                name: "Power cuts", value: drive.cuts.map(Fmt.count),
                about: "Times that the disk lost power without a warning, as when a battery ends or a cable comes out. macOS calls them unsafe shutdowns. Some are normal.")
        }
    }
}

/// A value with its name, which opens what it means. The explanation stays out of the way until someone asks.
private struct Term: View {
    let name: String
    let value: String?
    var note: String?
    let about: String
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(name).secondaryText(12)
                    Image(systemName: "info.circle").font(.system(size: 10)).foregroundStyle(Ink.muted)
                        .opacity(hovering || open ? 1 : 0.35)
                }
                if let value { Figure(value, size: 18) } else { Text("Not reported").secondaryText(13).frame(height: 22) }
                if let note { Text(note).secondaryText(11).monospacedDigit() }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(about)
        .accessibilityLabel(name).accessibilityValue([value ?? "Not reported", note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(about)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(about).secondaryText().lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(width: 270, alignment: .leading).padding(16).background(Ink.panel)
        }
    }
}
