import BrisaCore
import SwiftUI

/// The wind with a dot in the corner, while an alert was not read. A template, so that macOS keeps choosing the color.
@MainActor enum MenuMark {
    static let unread: NSImage = {
        let size = NSFont.menuBarFont(ofSize: 0).pointSize
        let wind = NSImage(systemSymbolName: "wind", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular)) ?? NSImage()
        // The wind keeps its place, and the dot takes a corner that is empty in the drawing.
        let whole = NSSize(width: wind.size.width + 4, height: wind.size.height + 4)
        let image = NSImage(size: whole, flipped: false) { _ in
            wind.draw(in: NSRect(origin: NSPoint(x: 0, y: 2), size: wind.size))
            let dot = NSRect(x: whole.width - 6, y: whole.height - 6.5, width: 6, height: 6)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.75, dy: -1.75)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}

/// The symbol in the menu bar, with a number beside it when the person wants one.
struct MenuLabel: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Preference.menuValue) private var value = MenuValue.icon
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false
    private var number: String? {
        let engine = Engine.shared
        switch value {
        case .icon: return nil
        case .cpu: return engine.monitor.reading?.cpu.map(Fmt.percent)
        case .memory:
            return engine.monitor.reading.flatMap { reading in
                reading.ram.map { Fmt.percent(100 * Double($0) / Double(max(1, reading.total))) }
            }
        case .temperature:
            return engine.heat.main.flatMap { engine.heat.reading?.typical($0) }
                .map { Fmt.temperature($0, fahrenheit: fahrenheit) }
        }
    }
    var body: some View {
        HStack(spacing: 4) {
            if Engine.shared.alerts.unread > 0 {
                Image(nsImage: MenuMark.unread).accessibilityLabel("Brisa, unread alerts")
            } else {
                Image(systemName: "wind").accessibilityLabel("Brisa")
            }
            if let number { Text(number).monospacedDigit() }
        }
        // With the window closed, only the menu bar knows how to open it again.
        .onAppear { Engine.shared.openMain = { [openWindow] in openWindow(id: "main") } }
    }
}

/// The Mac at a glance and the two or three things a person may want to do about it, without opening the window.
struct MenuPanel: View {
    @Environment(Monitor.self) private var monitor
    @Environment(HeatMonitor.self) private var heat
    @Environment(NetworkMonitor.self) private var network
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router
    @Environment(Alerts.self) private var alerts
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.still) private var still
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false
    @State private var asking: (row: ProcessRow, force: Bool)?
    @State private var page = Page.readings
    @State private var shown = false
    /// A popover would close the panel, so the settings and the alerts take the place of the readings.
    private enum Page { case readings, alerts, settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            switch page {
            case .settings: Preferences().padding(14).card(16)
            case .alerts: AlertList(height: 360) { dismiss() }.padding(14).card(16)
            case .readings:
                newest
                readings
                connection
                programs
                cleanup
            }
            footer
        }
        .padding(16).frame(width: 330).background(Ink.background).foregroundStyle(Ink.text).tint(Ink.pink)
        .background(WindowWatch { shown = $0 })
        .task(id: shown) { await monitor.pollProcesses(active: shown) }
        .task(id: shown) { if shown { await network.watch() } }
        .onChange(of: shown) { _, now in
            Engine.shared.panel = now
            if !now {
                asking = nil
                page = .readings
            }
        }
    }

    private func open(_ screen: Destination?) {
        if let screen { router.go(screen) }
        openWindow(id: "main")
        AppDelegate.dock(true)
        dismiss()
    }

    // MARK: Readings

    private var header: some View {
        HStack(spacing: 8) {
            Image("Breeze").resizable().interpolation(.high).scaledToFit().frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text("Brisa").font(Face.display(17)).accessibilityIdentifier("menu-panel")
            Spacer()
            if let state = heat.reading?.state, state != .nominal {
                Chip(state.name + " heat", symbol: "thermometer.medium", tint: state.color)
            }
            turn(.alerts, !alerts.on ? "bell.slash" : alerts.unread > 0 ? "bell.fill" : "bell", "Alerts")
                .overlay(alignment: .topTrailing) {
                    if page != .alerts { AlertCount(count: alerts.unread).offset(x: 1, y: -1).allowsHitTesting(false) }
                }
            turn(.settings, "gearshape.fill", "Settings")
        }
    }
    private func turn(_ other: Page, _ symbol: String, _ name: String) -> some View {
        Button {
            withAnimation(still ? nil : Motion.touch) { page = page == other ? .readings : other }
        } label: {
            Image(systemName: page == other ? "xmark" : symbol).font(.system(size: 12)).steady()
                .foregroundStyle(Ink.muted).frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(page == other ? "Close " + name.lowercased() : name)
            .accessibilityIdentifier("panel-" + name.lowercased())
    }

    /// The newest alert that was not read, above everything else.
    @ViewBuilder private var newest: some View {
        if let note = alerts.notes.first(where: { !$0.read }) {
            VStack(alignment: .leading, spacing: 2) {
                AlertRow(note: note) {
                    dismiss()
                    alerts.open(note)
                }
                if note.sample { SampleChip().padding([.leading, .bottom], 8) }
            }.padding(6).card(16)
        }
    }

    private var readings: some View {
        let reading = monitor.reading
        let ram = reading.flatMap { value in value.ram.map { Double($0) / Double(max(1, value.total)) } }
        let disk = monitor.disk.map { Double($0.used) / Double(max(1, $0.total)) }
        let warm = heat.main.flatMap { heat.reading?.typical($0) }
        return VStack(spacing: 2) {
            line("CPU", reading?.cpu.map { $0 / 100 }, reading?.cpu.map(Fmt.percent), Ink.coral) {
                router.processByCPU = true
                open(.processes)
            }
            line("Memory", ram, reading?.ram.map(Fmt.bytes), Ink.violet) {
                router.processByCPU = false
                open(.processes)
            }
            line("Disk", disk, monitor.disk.map { Fmt.bytes($0.free) + " free" }, Ink.mint) { open(.storage) }
            if let warm {
                line(
                    "Heat", warm / TemperatureView.limit, Fmt.temperature(warm, fahrenheit: fahrenheit), Ink.coral
                ) { open(.temperature) }
            }
        }.padding(6).card(16)
    }

    private func line(
        _ name: String, _ share: Double?, _ text: String?, _ color: Color, _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(name).font(Face.text(13, .medium)).foregroundStyle(Ink.muted).frame(width: 58, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.track)
                        if let share {
                            Capsule().fill(color).frame(width: max(6, geo.size.width * CGFloat(min(1, max(0, share)))))
                                .animation(still ? nil : Motion.flow, value: share)
                        }
                    }
                }.frame(height: 6)
                Text(text ?? "—").font(Face.text(13, .bold)).monospacedDigit().lineLimit(1)
                    .frame(width: 92, alignment: .trailing)
            }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle()).rowSurface()
        }.buttonStyle(.plain).accessibilityLabel(name + ", " + (text ?? "no reading"))
    }

    private var connection: some View {
        let speed = network.traffic.last
        let tunnel = network.snapshot?.tunnels.first
        return Button {
            open(.network)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: tunnel == nil ? network.snapshot?.physical?.kind.symbol ?? "network" : "lock.shield.fill")
                    .font(.system(size: 14)).foregroundStyle(tunnel == nil ? Ink.mint : Ink.violet).frame(width: 22)
                Text(tunnel.map { $0.name ?? "VPN on" } ?? network.snapshot?.physical?.title ?? network.route?.interface ?? "Reading…")
                    .font(Face.text(13, .bold)).lineLimit(1)
                Spacer(minLength: 4)
                rate("arrow.down", speed?.down)
                rate("arrow.up", speed?.up)
            }.padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle()).card(16)
        }.buttonStyle(.plain)
    }
    private func rate(_ symbol: String, _ value: Double?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.muted)
            Text(value.map(Fmt.rate) ?? "—").font(Face.text(12)).monospacedDigit().lineLimit(1)
        }
    }

    // MARK: Actions

    private var programs: some View {
        let top = Array(monitor.rows.filter { ($0.cpu ?? 0) >= 1 }.sorted { ($0.cpu ?? 0) > ($1.cpu ?? 0) }.prefix(3))
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Using the most").font(Face.text(13, .medium)).foregroundStyle(Ink.muted)
                Spacer()
                Button("All") {
                    router.processByCPU = true
                    open(.processes)
                }.buttonStyle(LinkStyle())
            }.padding(.horizontal, 8).padding(.vertical, 4)
            if let asking {
                confirmation(asking.row, asking.force)
            } else if top.isEmpty {
                Text(monitor.rows.isEmpty ? "Reading…" : "Nothing busy now").secondaryText(12).padding(.horizontal, 8)
                    .frame(height: 34)
            } else {
                ForEach(top) { row in
                    HStack(spacing: 10) {
                        if let owner = row.owner {
                            AppIcon(info: AppInfo.at(owner), size: 22)
                        } else {
                            Image(systemName: "gearshape").foregroundStyle(Ink.muted).frame(width: 22, height: 22)
                        }
                        Text(row.name).font(Face.text(13, .medium)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(row.cpu.map(Fmt.percent) ?? "—").font(Face.text(13, .bold)).monospacedDigit()
                        StopButton(row: row) { force in asking = (row, force) }.frame(width: 32)
                    }.padding(.leading, 8).frame(height: 34).rowSurface()
                }
            }
            if let message = monitor.message {
                Text(message.text).font(Face.text(12)).foregroundStyle(message.good ? Ink.mint : Ink.gold)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.vertical, 4)
            }
        }.padding(6).card(16)
    }

    /// An alert would close the panel, so the question takes the place of the list.
    private func confirmation(_ row: ProcessRow, _ force: Bool) -> some View {
        let words = StopWords(row: row, force: force)
        return VStack(alignment: .leading, spacing: 8) {
            Text(words.title).font(Face.text(14, .bold)).lineLimit(2)
            Text(words.warning).secondaryText(12).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(words.verb) {
                    asking = nil
                    Task { await monitor.end(row, force: force) }
                }.buttonStyle(ActionStyle(primary: true))
                Button("Cancel") { asking = nil }.buttonStyle(ActionStyle())
            }
        }.padding(8)
    }

    private var cleanup: some View {
        let ready = library.tiers[.recommended]?[.all]
        let title: String =
            if library.cleaning {
                "Moving to the Trash"
            } else if library.busy {
                "Scanning"
            } else if !library.selected.isEmpty {
                Fmt.items(library.selected.count) + " selected"
            } else if let ready, ready.count > 0 {
                Fmt.bytes(ready.bytes) + " recommended"
            } else if library.canReview {
                "Nothing recommended"
            } else {
                "Find what can go"
            }
        let detail: String =
            if library.busy {
                Fmt.items(library.status.visited)
            } else if ready != nil || !library.selected.isEmpty {
                "You check before it goes"
            } else {
                "The search only reads"
            }
        let idle = !library.busy && !library.cleaning && !library.canReview && library.selected.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: "trash").font(.system(size: 14)).foregroundStyle(Ink.pink).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Face.text(13, .bold)).monospacedDigit()
                Text(detail).secondaryText(11).monospacedDigit()
            }.lineLimit(1)
            Spacer(minLength: 4)
            Button(idle ? "Find" : "Open") {
                if idle && library.report.isEmpty { library.scan() } else { open(.cleanup) }
            }.buttonStyle(ActionStyle(primary: ready?.count ?? 0 > 0))
        }.padding(.horizontal, 14).padding(.vertical, 10).card(16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Open Brisa") { open(nil) }.buttonStyle(ActionStyle()).accessibilityIdentifier("open-brisa")
            Button {
                open(.assistant)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Ink.pink)
                    Text("Ask AI")
                }
            }.buttonStyle(ActionStyle(quiet: true))
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(ActionStyle(quiet: true)).help("Quit Brisa")
        }
    }
}

/// The panel of the menu bar stays in memory after it closes. Its window says whether somebody can see it.
private struct WindowWatch: NSViewRepresentable {
    let change: @MainActor (Bool) -> Void

    final class Probe: NSView {
        var change: (@MainActor (Bool) -> Void)?
        private var token: (any NSObjectProtocol)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = window.map {
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification, object: $0, queue: .main
                ) { [weak self] _ in MainActor.assumeIsolated { self?.report() } }
            }
            // The view is still being placed. The answer waits for the next turn.
            Task { [weak self] in self?.report() }
        }
        private func report() { change?(window?.occlusionState.contains(.visible) == true) }
    }
    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.change = change
        return view
    }
    func updateNSView(_ view: Probe, context: Context) { view.change = change }
}
