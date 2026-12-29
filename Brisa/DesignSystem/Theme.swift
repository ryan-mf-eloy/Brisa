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
    static let colors = [violet, mint, coral, pink, Color(hex: 0x79B8F7), Color(hex: 0xE3BF77)]
}

enum Fmt {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
    static func percent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + "%"
    }
    static func time(_ date: Date?) -> String {
        date?.formatted(date: .omitted, time: .standard) ?? "Aguardando leitura"
    }
    static func date(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .omitted) ?? "Sem data"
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
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 14).frame(minHeight: 34)
            .foregroundStyle(primary ? Ink.background : Ink.text)
            .background(primary ? Ink.pink : Ink.raised, in: RoundedRectangle(cornerRadius: 10))
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
            .contentShape(Rectangle())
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
    let offset: Int
    let count: Int
    let change: (Int) -> Void
    var body: some View {
        HStack {
            Text(count == 0 ? "Nenhum item" : "\(offset + 1)–\(min(offset+100,count)) de \(count)").secondaryText(
                12)
            Spacer()
            if count > 100 {
                Button("Anterior", systemImage: "chevron.left") { change(max(0, offset - 100)) }.disabled(
                    offset == 0)
                Button("Próxima", systemImage: "chevron.right") { change(offset + 100) }.disabled(
                    offset + 100 >= count)
            }
        }.padding(12)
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
