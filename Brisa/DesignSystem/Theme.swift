import BrisaCore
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
    static let rule = Color(hex: 0x414249)
    static let text = Color(hex: 0xF8F8FA)
    static let muted = Color(hex: 0xB4B6C0)
    static let pink = Color(hex: 0xFA6195)
    static let coral = Color(hex: 0xFD8E78)
    static let violet = Color(hex: 0xA596FF)
    static let mint = Color(hex: 0x49CFB2)
    static let sky = Color(hex: 0x79B8F7)
    static let gold = Color(hex: 0xE3BF77)
    static let colors = [violet, mint, coral, pink, sky, gold]
}

enum Fmt {
    // The interface is in Portuguese. Numbers and dates follow it whatever the region of the Mac.
    static let locale = Locale(identifier: "pt_BR")
    static func bytes(_ value: Int64) -> String {
        value.formatted(ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: locale))
    }
    static func count(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
    static func items(_ value: Int) -> String { value == 1 ? "1 item" : count(value) + " itens" }
    static func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%"
    }
    static func time(_ date: Date?) -> String {
        date?.formatted(
            Date.FormatStyle(locale: locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
            ?? "Aguardando leitura"
    }
    static func date(_ date: Date?) -> String {
        date?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)) ?? "Sem data"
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
    func card(_ radius: CGFloat = 16) -> some View {
        background(Ink.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Ink.rule, lineWidth: 1))
    }
    func secondaryText(_ size: CGFloat = 13) -> some View {
        font(.system(size: size)).foregroundStyle(Ink.muted)
    }
    func pageTitle() -> some View { font(.system(size: 24, weight: .semibold)) }
    func sectionTitle() -> some View { font(.system(size: 18, weight: .semibold)) }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View { Face(primary: primary, configuration: configuration) }
}

private struct Face: View {
    let primary: Bool
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    var body: some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 34)
            .foregroundStyle(primary ? Ink.background : Ink.text)
            .background(primary ? Ink.pink : Ink.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).fill(Ink.text.opacity(hovering && enabled ? 0.08 : 0)))
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
            .contentShape(Rectangle()).onHover { hovering = $0 }
    }
}

struct TileIcon: View {
    let symbol: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.43, weight: .medium))
            .frame(width: size, height: size)
            .background(Ink.raised, in: RoundedRectangle(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

struct Note: View {
    let text: String
    var symbol = "info.circle"
    var tint = Ink.mint
    init(_ text: String, symbol: String = "info.circle", tint: Color = Ink.mint) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).secondaryText().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PageBar: View {
    static let size = 100
    let offset: Int
    let count: Int
    let change: (Int) -> Void
    private var range: String {
        guard count > 0 else { return "Nenhum item" }
        let last = min(offset + Self.size, count)
        return "\(Fmt.count(offset + 1))–\(Fmt.count(last)) de \(Fmt.count(count))"
    }
    var body: some View {
        HStack {
            Text(range).secondaryText(12).monospacedDigit()
            Spacer()
            if count > Self.size {
                Button("Página anterior", systemImage: "chevron.left") { change(max(0, offset - Self.size)) }
                    .disabled(offset == 0)
                Button("Próxima página", systemImage: "chevron.right") { change(offset + Self.size) }
                    .disabled(offset + Self.size >= count)
            }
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
            Image(systemName: symbol).font(.system(size: 30, weight: .medium)).foregroundStyle(tint)
                .frame(width: 72, height: 72)
                .background(Ink.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            Text(title).sectionTitle().multilineTextAlignment(.center)
            Text(text).secondaryText().multilineTextAlignment(.center).frame(maxWidth: 420)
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
    private var symbol: String {
        switch value {
        case .off: "square"
        case .mixed: "minus.square.fill"
        case .on: "checkmark.square.fill"
        }
    }
    private var spoken: String {
        switch value {
        case .off: "desmarcado"
        case .mixed: "parcialmente marcado"
        case .on: "marcado"
        }
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(value == .off ? Ink.muted : Ink.pink)
                .frame(width: 28, height: 28).contentShape(Rectangle()).opacity(enabled ? 1 : 0.35)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(spoken).accessibilityAddTraits(.isToggle)
    }
}

struct RiskBadge: View {
    let item: Entry
    private var symbol: String {
        switch item.risk {
        case .protected: "lock.fill"
        case .moderate: "exclamationmark.circle"
        case .high: "exclamationmark.triangle.fill"
        }
    }
    private var tint: Color {
        switch item.risk {
        case .protected: Ink.muted
        case .moderate: Ink.gold
        case .high: Ink.coral
        }
    }
    var body: some View {
        Label(item.incomplete && item.risk != .protected ? "Protegido" : item.risk.label, systemImage: symbol)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 8).frame(height: 22)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

struct Stat: View {
    let title: String
    let value: String
    var tint = Ink.text
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).secondaryText(12)
            Text(value).font(.system(size: 18, weight: .semibold)).foregroundStyle(tint)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A curve through the samples that never goes above or below two neighbors, so it shows no value that was not read.
/// Brisa draws with shapes: Canvas and Swift Charts end the app where Metal does not accept the GPU, as in an Intel VM.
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
