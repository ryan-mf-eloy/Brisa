import BrisaCore
import SwiftUI

/// One group of advice: how much it holds, why it is there and its part of everything that was found.
struct TierCard: View {
    let tier: Tier
    let tally: Tally?
    let whole: Int64
    let active: Bool
    let choose: () -> Void
    @State private var hovering = false
    @Environment(\.still) private var still
    private var spoken: String {
        guard let tally else { return tier.label }
        return "\(tier.label), \(Fmt.items(tally.count)), \(Fmt.bytes(tally.bytes))"
    }
    var body: some View {
        let share: Double = whole > 0 ? Double(tally?.bytes ?? 0) / Double(whole) : 0
        let size: String = tally.map { Fmt.bytes($0.bytes) } ?? "None"
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: tier.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tier.color)
                    Text(tier.label).font(Face.text(13, .bold))
                    Spacer(minLength: 0)
                }
                Figure(size, size: 25)
                Text(tier.reason).secondaryText(11)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.track)
                        if share > 0 {
                            Capsule().fill(tier.color).frame(width: max(4, geo.size.width * CGFloat(min(1, share))))
                        }
                    }
                }.frame(height: 4).padding(.top, 3).animation(still ? nil : Motion.flow, value: share)
            }
            .lineLimit(1).padding(14).background(Ink.text.opacity(hovering && !active ? 0.03 : 0)).card(18)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tier.color, lineWidth: 2)
                    .opacity(active ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(spoken)
        .accessibilityHint(tier.reason).accessibilityIdentifier("tier-\(tier)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// An action written as a word, for lists where a button would be too heavy.
struct LinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Face.text(13, .bold)).foregroundStyle(Ink.pink).lineLimit(1).fixedSize()
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}

struct GroupRow: View {
    @Environment(LibraryModel.self) private var model
    let group: CacheGroup
    let focused: Bool
    let mark: (CacheGroup) -> Void
    let choose: () -> Void
    let open: () -> Void
    var body: some View {
        let info = AppInfo.find(group.origin)
        let marked = model.markedOrigins[group.origin] ?? 0
        HStack(spacing: 8) {
            Mark(
                label: "Select cache of " + info.name,
                value: marked == 0 ? .off : marked >= group.tally.eligible ? .on : .mixed
            ) { mark(group) }.disabled(group.tally.eligible == 0)
            Button(action: choose) {
                HStack(spacing: 12) {
                    AppIcon(info: info, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text(marked > 0 ? "\(Fmt.count(marked)) selected" : Fmt.items(group.tally.count))
                            .secondaryText(12).monospacedDigit()
                    }
                    Spacer(minLength: 2)
                    Text(Fmt.bytes(group.tally.bytes)).font(Face.text(14, .bold)).monospacedDigit().fixedSize()
                }.frame(height: 54).contentShape(Rectangle())
            }.buttonStyle(.plain).help(group.origin)
            Button(action: open) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.muted)
                    .frame(width: 26, height: 40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("See files of " + info.name)
        }.padding(.horizontal, 6).rowSurface(active: focused)
    }
}

struct CandidateRow: View {
    @Environment(LibraryModel.self) private var model
    let item: Entry
    let focused: Bool
    let choose: () -> Void
    var body: some View {
        let marked = model.holds(item)
        HStack(spacing: 8) {
            if item.canSelect {
                Mark(label: "Select " + item.name, value: marked ? .on : .off) {
                    model.select(item, !marked)
                    choose()
                }
            } else {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Ink.muted)
                    .frame(width: 28, height: 28).help(item.impact).accessibilityLabel("Protected")
            }
            Button(action: choose) {
                HStack(spacing: 12) {
                    ItemIcon(item: item, size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle)
                        Text(Fmt.path((item.path as NSString).deletingLastPathComponent, home: model.home))
                            .secondaryText(12).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 2)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text((item.incomplete ? "≥ " : "") + Fmt.bytes(item.bytes)).font(Face.text(14, .bold))
                            .monospacedDigit()
                        Text(Fmt.date(item.date)).secondaryText(12)
                    }.fixedSize().frame(minWidth: 92, alignment: .trailing)
                }.frame(height: 54).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.path)
        }.padding(.leading, 6).padding(.trailing, 12).rowSurface(active: focused)
    }
}

// MARK: Details

/// The advice in blocks, its name and one sentence. Color is never the only sign.
struct Advice: View {
    let tier: Tier
    let reason: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TierBadge(tier: tier)
            Meter(level: tier == .protected ? 0 : tier.rawValue + 1, of: 3, color: tier.color)
            Text(reason).secondaryText(13).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

struct ItemName: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        // Identifiers have no spaces. They may break after a dot, never in the middle of a word.
        Text(text.contains(" ") ? text : text.replacingOccurrences(of: ".", with: ".\u{200B}"))
            .font(Face.display(18)).fixedSize(horizontal: false, vertical: true).accessibilityLabel(text)
    }
}

/// The path is also the way to the Finder.
struct PlaceLink: View {
    let path: String
    let home: String
    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "folder").font(.system(size: 11))
                Text(Fmt.path(path, home: home)).font(Face.text(12)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(Ink.muted).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show in Finder: " + path).accessibilityLabel("Show in Finder, " + path)
            .accessibilityIdentifier("show-in-finder")
    }
}

/// A name on one side and its value on the other.
struct DetailLine: View {
    let title, value: String
    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).secondaryText(12)
            Spacer(minLength: 8)
            Text(value).font(Face.text(13, .bold)).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: Progress

/// The items leave as small leaves, carried to the Trash in the center.
struct MoveProgress: View {
    @Environment(LibraryModel.self) private var model
    var body: some View {
        let fraction = Double(model.moveDone) / Double(max(1, model.moveTotal))
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindProgress(fraction: fraction, symbol: "trash.fill").frame(width: 320, height: 182)
            RollingFigure(Fmt.percent(100 * fraction), size: 54).padding(.top, 22)
            Text("\(Fmt.count(model.moveDone)) of \(Fmt.items(model.moveTotal))").secondaryText(15).monospacedDigit()
            Text(model.moveName.isEmpty ? " " : model.moveName).secondaryText(12).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 440).padding(.top, 12)
            HStack(spacing: 8) {
                Button(model.stopping ? "Stopping…" : "Stop") { model.stopCleaning() }
                    .buttonStyle(ActionStyle()).disabled(model.stopping)
                InfoTip("Each item is checked again before it goes. What already went stays in the Trash.")
            }.padding(.top, 24)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
