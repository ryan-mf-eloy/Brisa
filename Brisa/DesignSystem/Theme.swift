import BrisaCore
import CoreText
import SwiftUI

extension Color {
    init(hex: Int) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, opacity: 1)
    }
}

enum Ink {
    static let background = Color(hex: 0x18181C)
    static let panel = Color(hex: 0x212226)
    static let raised = Color(hex: 0x3B3E46)
    /// Empty part of a gauge or bar.
    static let track = Color(hex: 0x2A2B31)
    static let text = Color(hex: 0xF8F8FA)
    static let muted = Color(hex: 0xB4B6C0)
    static let pink = Color(hex: 0xFA6195)
    static let coral = Color(hex: 0xFD8E78)
    static let violet = Color(hex: 0xA596FF)
    static let mint = Color(hex: 0x49CFB2)
    static let sky = Color(hex: 0x69ABFA)
    static let gold = Color(hex: 0xE3BF77)
    /// Neighbors in this order stay distinct also for people with color blindness.
    static let colors = [violet, mint, coral, sky, pink, gold]
}

/// Two families bundled with the app. Outfit, round like the logo, is for titles and figures. Figtree is for reading.
/// Each size has one job, so that the eye finds the figure first, then the title, then the details.
enum Face {
    enum Weight: String { case regular = "Regular", medium = "Medium", bold = "SemiBold" }
    static func display(_ size: CGFloat, _ weight: Weight = .bold) -> Font {
        .custom("Outfit-" + (weight == .bold ? "SemiBold" : "Medium"), fixedSize: size)
    }
    static func text(_ size: CGFloat = 13, _ weight: Weight = .regular) -> Font {
        .custom("Figtree-" + weight.rawValue, fixedSize: size)
    }
    /// Only for this process. Nothing is installed on the Mac.
    static func register(_ folder: URL? = Bundle.main.url(forResource: "Fonts", withExtension: nil)) -> Int {
        guard let folder,
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return 0 }
        return files.filter { $0.pathExtension == "ttf" }
            .count { CTFontManagerRegisterFontsForURL($0 as CFURL, .process, nil) }
    }
}

enum Fmt {
    // The interface is in English. Numbers and dates follow it whatever the region of the Mac.
    static let locale = Locale(identifier: "en_US")
    private static let clock = Locale(identifier: "en_GB")
    static func bytes(_ value: Int64) -> String {
        value.formatted(ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: locale))
    }
    static func count(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
    static func items(_ value: Int) -> String { value == 1 ? "1 item" : count(value) + " items" }
    static func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%"
    }
    static func temperature(_ celsius: Double, fahrenheit: Bool = false) -> String {
        let value = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return value.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "\u{00A0}°"
            + (fahrenheit ? "F" : "C")
    }
    static func rpm(_ value: Double) -> String { count(Int(value.rounded())) + "\u{00A0}rpm" }
    static func time(_ date: Date?) -> String {
        date?.formatted(
            Date.FormatStyle(locale: clock).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
            ?? "—"
    }
    static func date(_ date: Date?) -> String {
        date?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)) ?? "No date"
    }
    /// Home folder as a tilde, as people write it. The full path stays in the tooltip and in the confirmation.
    static func path(_ path: String, home: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
    static func icon(_ item: Entry) -> String {
        if item.installer { return "shippingbox" }
        switch item.kind {
        case .application: return "app.dashed"
        case .directory: return "folder"
        case .package: return "shippingbox"
        case .file: return item.cache ? "archivebox" : "doc"
        }
    }
}

extension View {
    func card(_ radius: CGFloat = 20) -> some View {
        background(Ink.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    func secondaryText(_ size: CGFloat = 13) -> some View { font(Face.text(size)).foregroundStyle(Ink.muted) }
    func strongText(_ size: CGFloat = 13) -> some View { font(Face.text(size, .bold)) }
    func pageTitle() -> some View { font(Face.display(27)) }
    func sectionTitle() -> some View { font(Face.display(18)) }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    /// Without a background, for actions that should not compete with the others.
    var quiet = false
    func makeBody(configuration: Configuration) -> some View {
        Surface(primary: primary, quiet: quiet, configuration: configuration)
    }
}

private struct Surface: View {
    let primary, quiet: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false
    private var fill: Color {
        if primary { return Ink.pink }
        return quiet ? Color.clear : Ink.track
    }
    private var scale: CGFloat {
        guard enabled && !still else { return 1 }
        return configuration.isPressed ? 0.95 : hovering && primary ? 1.025 : 1
    }
    var body: some View {
        configuration.label.font(Face.text(13, .bold))
            .lineLimit(1).fixedSize().padding(.horizontal, quiet ? 10 : 17).frame(minHeight: 34)
            .foregroundStyle(primary ? Ink.background : quiet && !hovering ? Ink.muted : Ink.text)
            .background(fill, in: Capsule())
            .overlay(Capsule().fill(Ink.text.opacity(hovering && enabled ? (primary ? 0.16 : 0.07) : 0)))
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(scale)
            .contentShape(Capsule()).onHover { hovering = $0 }
            .animation(still ? nil : .spring(duration: 0.28, bounce: 0.4), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

/// A large number with its unit in a lighter tone, read as one text.
struct Figure: View {
    let text: String
    var size: CGFloat = 28
    init(_ text: String, size: CGFloat = 28) {
        self.text = text
        self.size = size
    }
    var body: some View {
        let cut = text.lastIndex(where: \.isWhitespace) ?? text.endIndex
        (Text(text[..<cut]).font(Face.display(size))
            + Text(text[cut...]).font(Face.display(size * 0.5, .medium)).foregroundStyle(Ink.muted))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
}

struct TileIcon: View {
    let symbol: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.43, weight: .medium))
            .frame(width: size, height: size)
            .background(Ink.track, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A message that needs attention. Explanations use `InfoTip` instead.
struct Note: View {
    let text: String
    var symbol = "info.circle"
    var tint = Ink.muted
    init(_ text: String, symbol: String = "info.circle", tint: Color = Ink.muted) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
            Text(text).secondaryText().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Only for lists with more than one page.
struct PageBar: View {
    static let size = 100
    let offset: Int
    let count: Int
    let change: (Int) -> Void
    private var range: String {
        guard count > 0 else { return "No items" }
        let last = min(offset + Self.size, count)
        return "\(Fmt.count(offset + 1))–\(Fmt.count(last)) of \(Fmt.count(count))"
    }
    var body: some View {
        HStack {
            Text(range).secondaryText(12).monospacedDigit()
            Spacer()
            Button("Previous page", systemImage: "chevron.left") { change(max(0, offset - Self.size)) }
                .disabled(offset == 0)
            Button("Next page", systemImage: "chevron.right") { change(offset + Self.size) }
                .disabled(offset + Self.size >= count)
        }.labelStyle(.iconOnly).padding(.horizontal, 12).frame(height: 40)
    }
}

/// Full-area message for empty, blocked and waiting states. Same position and rhythm on every screen.
struct EmptyPane<Actions: View>: View {
    let symbol: String
    let title: String
    let text: String
    var tint = Ink.muted
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        VStack(spacing: 14) {
            WindRest(symbol: symbol, tint: tint).frame(width: 230, height: 116).padding(.bottom, 10)
            Text(title).font(Face.display(21)).multilineTextAlignment(.center)
            Text(text).secondaryText(14).multilineTextAlignment(.center).frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)
            actions().padding(.top, 4)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyPane where Actions == EmptyView {
    init(symbol: String, title: String, text: String, tint: Color = Ink.muted) {
        self.init(symbol: symbol, title: title, text: text, tint: tint, actions: { EmptyView() })
    }
}

/// Checkbox with a mixed state, used for single items and for groups.
struct Mark: View {
    enum Value { case off, mixed, on }
    let label: String
    let value: Value
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    private var spoken: String {
        switch value {
        case .off: "off"
        case .mixed: "mixed"
        case .on: "on"
        }
    }
    var body: some View {
        Button(action: action) {
            MarkBox(value: value).frame(width: 28, height: 28).contentShape(Rectangle()).opacity(enabled ? 1 : 0.35)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(spoken).accessibilityAddTraits(.isToggle)
    }
}

/// The check is drawn by hand, stroke by stroke, and the box answers with a small bounce.
struct MarkBox: View {
    let value: Mark.Value
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            shape.strokeBorder(Ink.muted.opacity(0.65), lineWidth: 1.5).opacity(value == .off ? 1 : 0)
            shape.fill(Ink.pink).scaleEffect(value == .off ? 0.3 : 1).opacity(value == .off ? 0 : 1)
            CheckLine().trim(from: 0, to: value == .on ? 1 : 0)
                .stroke(Ink.background, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .padding(4.5)
            Capsule().fill(Ink.background).frame(width: value == .mixed ? 8 : 0, height: 2.2)
        }
        .frame(width: 18, height: 18)
        .animation(still ? nil : .spring(duration: 0.32, bounce: 0.45), value: value)
    }
}

struct CheckLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.9))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return path
    }
}

extension Entry {
    /// Items that were not fully read count as protected, whatever their type.
    var shownRisk: Risk { incomplete ? .protected : risk }
}

extension Risk {
    var color: Color {
        switch self {
        case .protected: Ink.muted
        case .moderate: Ink.gold
        case .high: Ink.coral
        }
    }
    var symbol: String {
        switch self {
        case .protected: "lock.fill"
        case .moderate: "exclamationmark.circle"
        case .high: "exclamationmark.triangle.fill"
        }
    }
}

struct RiskBadge: View {
    let item: Entry
    var body: some View {
        let risk = item.shownRisk
        Label(risk.label, systemImage: risk.symbol).font(Face.text(12, .medium)).foregroundStyle(risk.color)
            .lineLimit(1).fixedSize()
    }
}

/// Label above, figure below. The color stays in the dot and the text keeps its contrast.
struct Stat: View {
    let title: String
    let value: String
    var tint: Color?
    var size: CGFloat = 20
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                if let tint { Circle().fill(tint).frame(width: 8, height: 8) }
                Text(title).secondaryText(12)
            }
            Figure(value, size: size)
        }.accessibilityElement(children: .combine)
    }
}

/// Parts of one whole. A part at zero draws nothing.
struct BarPlot: View {
    let values: [Int64]
    let colors: [Color]
    var body: some View {
        GeometryReader { geo in
            let total = values.reduce(0, +)
            let active = values.indices.filter { values[$0] > 0 }
            let width = max(0, geo.size.width - CGFloat(active.count - 1) * 3)
            HStack(spacing: 3) {
                ForEach(active, id: \.self) { i in
                    let part = width * CGFloat(values[i]) / CGFloat(total)
                    RoundedRectangle(cornerRadius: min(geo.size.height / 2, part / 2)).fill(colors[i])
                        .frame(width: part)
                }
            }
            if active.isEmpty { Capsule().fill(Ink.track) }
        }.accessibilityHidden(true)
    }
}

/// A curve through the samples that never goes above or below two neighbors, so it shows no value that was not read.
/// Brisa draws with shapes: Canvas and Swift Charts end the app where Metal does not accept the GPU, as in an Intel VM.
struct HistoryCurve: Shape {
    let samples: [CGPoint]
    let top: CGFloat
    let filled: Bool
    /// Limits of the horizontal axis, when several curves share it. By default, those of the samples.
    var span: ClosedRange<CGFloat>?
    func path(in rect: CGRect) -> Path {
        guard samples.count > 1, let start = span?.lowerBound ?? samples.first?.x,
            let end = span?.upperBound ?? samples.last?.x, end > start, top > 0
        else { return Path() }
        let points = samples.map {
            CGPoint(
                x: rect.minX + rect.width * ($0.x - start) / (end - start),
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
            path.addLine(to: CGPoint(x: points[points.count - 1].x, y: rect.maxY))
            path.addLine(to: CGPoint(x: points[0].x, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

/// Panes of System Settings where the person can review what Brisa may access.
enum PrivacyPane: String {
    case files = "Privacy_FilesAndFolders"
    case disk = "Privacy_AllFiles"
    case apps = "Privacy_AppBundles"
    func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + rawValue) {
            NSWorkspace.shared.open(url)
        }
    }
}
