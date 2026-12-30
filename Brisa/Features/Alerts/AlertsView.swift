import BrisaCore
import SwiftUI

extension AlertKind {
    var symbol: String {
        switch self {
        case .processor: "cpu"
        case .memory: "memorychip"
        case .space: "internaldrive"
        case .heat: "thermometer.high"
        case .battery: "battery.25percent"
        case .drive: "externaldrive"
        case .connection: "wifi.exclamationmark"
        case .block: "nosign"
        case .threat: "exclamationmark.shield"
        }
    }
    /// Where the click goes, for the tooltip and for VoiceOver.
    var place: String {
        switch self {
        case .processor, .memory: "Processes"
        case .space: "Cleanup"
        case .heat: "Temperature"
        case .battery, .drive: "Health"
        case .connection: "Network"
        case .block: "Block"
        case .threat: "Security"
        }
    }
}

extension AlertLevel {
    var color: Color {
        switch self {
        case .info: Ink.mint
        case .warning: Ink.gold
        case .urgent: Ink.coral
        }
    }
}

/// How many alerts wait, in a corner of the bell.
struct AlertCount: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text(count > 9 ? "9+" : "\(count)").font(Face.text(9, .bold)).monospacedDigit().foregroundStyle(Ink.background)
                .padding(.horizontal, 4).frame(minWidth: 15).frame(height: 15).background(Ink.pink, in: Capsule())
                .fixedSize().transition(.scale)
        }
    }
}

/// In the sidebar, on every screen.
struct AlertBell: View {
    @Environment(Alerts.self) private var alerts
    @Environment(\.still) private var still
    @State private var open = false
    @State private var ring = 0.0
    /// What VoiceOver says. It waits while the list is open: when a button changes, the list that belongs to it leaves
    /// the elements VoiceOver can reach. For the same reason, what changes is drawn beside the button and not in it.
    @State private var spoken = ""

    var body: some View {
        ZStack {
            Image(systemName: !alerts.on ? "bell.slash" : alerts.unread > 0 ? "bell.fill" : "bell")
                .font(.system(size: 14)).foregroundStyle(alerts.unread > 0 ? Ink.text : Ink.muted.opacity(0.8)).steady()
                .rotationEffect(.degrees(ring), anchor: .top)
                .overlay(alignment: .topTrailing) { AlertCount(count: alerts.unread).offset(x: 9, y: -6) }
                .animation(still ? nil : Motion.touch, value: alerts.unread)
                .accessibilityHidden(true)
            Button {
                alerts.hide()
                open.toggle()
            } label: {
                Color.clear.frame(width: 44, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Alerts").accessibilityLabel("Alerts").accessibilityValue(spoken)
            .accessibilityIdentifier("alerts")
            .popover(isPresented: $open, arrowEdge: .trailing) {
                AlertList { open = false }.padding(18).frame(width: 350).foregroundStyle(Ink.text).background(Ink.panel)
            }
        }
        .onChange(of: open ? nil : alerts.unread, initial: true) { _, count in
            if let count { spoken = count == 0 ? "" : "\(count) unread" }
        }
        .onChange(of: alerts.fresh?.id) { _, id in if id != nil { swing() } }
    }

    /// The bell moves twice, as one that was touched.
    private func swing() {
        guard !still else { return }
        ring = 16
        withAnimation(.spring(duration: 0.9, bounce: 0.75)) { ring = 0 }
    }
}

/// What happened, the newest first. The same list is in the panel of the menu bar.
struct AlertList: View {
    @Environment(Alerts.self) private var alerts
    var height: CGFloat = 400
    /// The list goes away when it takes the person to another place.
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text("Alerts").font(Face.display(17)).accessibilityIdentifier("alerts-title")
                if alerts.notes.contains(where: \.sample) { SampleChip() }
                Spacer(minLength: 0)
                if alerts.unread > 0 {
                    Button("Mark all read") { alerts.readAll() }.buttonStyle(LinkStyle()).accessibilityIdentifier("alerts-read")
                } else if !alerts.notes.isEmpty {
                    Button("Clear") { alerts.clear() }.buttonStyle(LinkStyle()).accessibilityIdentifier("alerts-clear")
                }
            }.frame(height: 24)
            if alerts.notes.isEmpty { empty } else { list }
            AlertDoor()
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(alerts.notes) { note in
                    AlertRow(note: note) {
                        close()
                        alerts.open(note)
                    }
                }
            }
        }.frame(height: min(height, CGFloat(alerts.notes.count) * 96)).padding(.horizontal, -8)
    }

    private var empty: some View {
        HStack(spacing: 12) {
            TileIcon(symbol: alerts.on ? "bell" : "bell.slash", size: 38).foregroundStyle(Ink.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text(alerts.on ? "All quiet" : "Alerts are off").font(Face.text(14, .bold))
                Text(alerts.on ? "What cannot wait shows here, once." : "Nothing is watched now.").secondaryText(12)
            }
            Spacer(minLength: 0)
            if !alerts.on { Button("Turn on") { alerts.on = true }.buttonStyle(LinkStyle()) }
        }.padding(.vertical, 6)
    }
}

/// Values made up for a test always say so.
struct SampleChip: View {
    var body: some View {
        Chip("Test data", symbol: "testtube.2", tint: Ink.gold).accessibilityIdentifier("test-data")
    }
}

/// The way to the notifications of macOS, only while it is closed.
struct AlertDoor: View {
    @Environment(Alerts.self) private var alerts
    @Environment(Permissions.self) private var permissions
    var body: some View {
        if alerts.on && permissions.notices != .on {
            HStack(spacing: 10) {
                Text(permissions.askingNotices ? "Answer at the top of the screen." : text).secondaryText(12)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !permissions.askingNotices {
                    Button(permissions.notices == .off ? "Open Settings" : "Allow") { Task { await permissions.askNotices() } }
                        .buttonStyle(LinkStyle()).accessibilityIdentifier("allow-notices")
                }
            }.task { await permissions.refreshNotices() }
        }
    }
    private var text: String {
        permissions.notices == .off ? "macOS does not show them outside Brisa." : "Show them also outside Brisa."
    }
}

struct AlertRow: View {
    @Environment(Alerts.self) private var alerts
    let note: AlertNote
    let open: () -> Void
    @State private var hovering = false

    private var tint: Color { note.ended == nil ? note.level.color : Ink.muted }
    private var when: String {
        let start = Self.ago(note.date)
        guard let ended = note.ended else { return start }
        let length = ended.timeIntervalSince(note.date)
        return start + (length > 0 ? " · Over " + Self.after(length) : " · Over")
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                TileIcon(symbol: note.kind.symbol, size: 34).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(note.title).font(Face.text(13, .bold)).lineLimit(1)
                        if !note.read { Circle().fill(Ink.pink).frame(width: 7, height: 7).accessibilityLabel("Unread") }
                    }
                    Text(note.text).secondaryText(12).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Text(when).font(Face.text(11)).foregroundStyle(Ink.muted.opacity(0.75)).lineLimit(1)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 8)
            }.padding(8).contentShape(Rectangle()).rowSurface()
        }
        .buttonStyle(.plain).help("Open " + note.kind.place)
        .accessibilityLabel(spoken).accessibilityHint("Opens " + note.kind.place).accessibilityIdentifier("alert-" + note.kind.rawValue)
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button {
                    alerts.remove(note)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).padding(4).help("Remove").accessibilityLabel("Remove " + note.title)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            if !note.read { Button("Mark as Read") { alerts.read(note) } }
            Button("Remove") { alerts.remove(note) }
            if let key = note.key, let name = Alerts.subject(key) {
                Divider()
                Button("Do Not Tell Me About \(name) Again") { alerts.mute(key) }
            }
        }
    }
    private var spoken: String {
        [note.read ? nil : "Unread", note.title, note.text, when].compactMap { $0 }.joined(separator: ". ")
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) h ago" }
        return Fmt.date(date)
    }
    static func after(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "at once" }
        if seconds < 3600 { return "after \(Int(seconds / 60)) min" }
        if seconds < 86400 { return "after \(Int(seconds / 3600)) h" }
        let days = Int(seconds / 86400)
        return days == 1 ? "after 1 day" : "after \(days) days"
    }
}

/// Appears beside the bell while the person is in Brisa, and goes away by itself. The list keeps it.
struct AlertToast: View {
    @Environment(Alerts.self) private var alerts
    @Environment(\.still) private var still
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let note = alerts.fresh {
                card(note).id(note.id)
                    .transition(still ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }.animation(still ? nil : Motion.flow, value: alerts.fresh?.id)
    }

    private func card(_ note: AlertNote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            line(note)
            if note.sample { SampleChip() }
        }
        .padding(14).frame(width: 340)
        .background(Ink.track, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, y: 8)
        .onAppear { AccessibilityNotification.Announcement(note.title + ". " + note.text).post() }
    }
    private func line(_ note: AlertNote) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Button {
                alerts.open(note)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: note.kind.symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(note.level.color)
                        .frame(width: 38, height: 38)
                        .background(Ink.raised.opacity(0.7), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.title).font(Face.text(14, .bold)).lineLimit(1)
                        Text(note.text).secondaryText(12).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open " + note.kind.place).accessibilityLabel(note.title + ". " + note.text)
                .accessibilityIdentifier("alert-toast")
            Button {
                alerts.hide()
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Close")
        }
    }
}

extension Router {
    /// The place where the subject of an alert is solved.
    func show(_ kind: AlertKind, _ key: String?) {
        switch kind {
        case .processor:
            processByCPU = true
            go(.processes)
            // The program is found by its name, with the button to stop it beside.
            if let key, key.hasPrefix("program:"), let name = Alerts.subject(key), name != "A web page" { search = name }
        case .memory:
            processByCPU = false
            go(.processes)
        case .space: go(.cleanup)
        case .heat: go(.temperature)
        case .battery, .drive: go(.health)
        case .connection: show(.status)
        case .block: show(.block)
        case .threat: go(.security)
        }
    }
}
