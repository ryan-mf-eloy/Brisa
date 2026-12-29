import BrisaCore
import Combine
import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case processes = "Processes"
    case temperature = "Temperature"
    case storage = "Storage"
    case cleanup = "Cleanup"
    case network = "Network"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .processes: "cpu"
        case .temperature: "thermometer.medium"
        case .storage: "internaldrive"
        case .cleanup: "trash"
        case .network: "network"
        }
    }
}

@MainActor @Observable final class Router {
    var current: Destination = .overview
    var search = ""
    var processByCPU = false
    var everySensor = false
    var previous: [Destination] = []
    /// Set by ⌘F until the search field of the screen takes the focus.
    var finding = false
    func go(_ destination: Destination) {
        if current != destination {
            previous.append(current)
            current = destination
            search = ""
        }
    }
    func back() {
        if let item = previous.popLast() {
            current = item
            search = ""
        }
    }
}

@main struct BrisaApp: App {
    @State private var router = Router()
    @State private var monitor = Monitor()
    @State private var library = LibraryModel()
    @State private var heat = HeatMonitor()
    @AppStorage(Soundboard.setting) private var sounds = true

    init() { _ = Face.register() }

    var body: some Scene {
        Window("Brisa", id: "main") {
            Shell()
                .environment(router).environment(monitor).environment(library).environment(heat)
                .environment(\.locale, Fmt.locale).font(Face.text()).modifier(MotionSetting())
                .preferredColorScheme(.dark)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Go") {
                ForEach(Array(Destination.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.rawValue) { router.go(screen) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
                }
                Divider()
                Button("Back") { router.back() }.keyboardShortcut("[").disabled(router.previous.isEmpty)
                Button("Find") {
                    // Screens without a list send the search to the processes.
                    let searchable =
                        router.current == .processes || (router.current == .cleanup && library.canReview)
                        || (router.current == .storage && library.hasResults)
                        || (router.current == .temperature && router.everySensor && heat.main != nil)
                    if !searchable { router.go(.processes) }
                    router.finding = true
                }.keyboardShortcut("f")
                Button("Refresh Readings") {
                    Task {
                        await monitor.update()
                        await heat.update()
                        if router.current == .processes { await monitor.refreshProcesses() }
                    }
                }.keyboardShortcut("r")
                Divider()
                Toggle("Interface Sounds", isOn: $sounds)
            }
        }
    }
}

private struct Shell: View {
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(HeatMonitor.self) private var heat
    @Environment(\.still) private var still
    @AppStorage(Soundboard.setting) private var sounds = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 92)
            Group {
                switch router.current {
                case .overview: Dashboard()
                case .processes: ProcessView()
                case .temperature: TemperatureView()
                case .storage: StorageView()
                case .cleanup: CleanupView()
                case .network: NetworkView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .entrance().id(router.current)
        }
        .background(Ink.background).foregroundStyle(Ink.text).tint(Ink.pink)
        .modifier(Feedback())
        .task(id: monitor.visible) { await monitor.run() }
        .task(id: monitor.visible) { await heat.run(while: monitor.visible) }
        .task(id: monitor.visible && router.current == .processes) {
            await monitor.pollProcesses(active: monitor.visible && router.current == .processes)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) {
            event in
            guard let window = event.object as? NSWindow, window.contentView != nil, window.title == "Brisa" else {
                return
            }
            monitor.visible = window.occlusionState.contains(.visible) && !window.isMiniaturized
        }
        .onDisappear { monitor.visible = false }
        .onAppear { monitor.visible = true }
    }

    private var sidebar: some View {
        VStack(spacing: 6) {
            Image("Breeze").resizable().interpolation(.high).scaledToFit().frame(width: 42, height: 42)
                .frame(height: 72).accessibilityLabel("Brisa")
            ZStack(alignment: .top) {
                // One capsule for the whole list: it slides to the chosen screen.
                Capsule().fill(Ink.track).frame(width: 52, height: 34)
                    .offset(y: CGFloat(Destination.allCases.firstIndex(of: router.current) ?? 0) * NavItem.step)
                VStack(spacing: 0) {
                    ForEach(Destination.allCases) { screen in
                        NavItem(screen: screen, active: router.current == screen) { router.go(screen) }
                    }
                }
            }
            Spacer()
            activity.padding(.bottom, 4)
            Button {
                sounds.toggle()
            } label: {
                Image(systemName: sounds ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 12)).foregroundStyle(Ink.muted.opacity(0.8))
                    .frame(width: 44, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(sounds ? "Turn sounds off" : "Turn sounds on")
                .accessibilityLabel("Interface sounds").accessibilityValue(sounds ? "on" : "off")
                .padding(.bottom, 14)
        }.animation(still ? nil : Motion.touch, value: router.current)
    }

    /// Long work stays visible, and one click away, on every screen.
    @ViewBuilder private var activity: some View {
        if library.busy && router.current != .storage {
            working("Scanning", Fmt.count(library.status.visited), .storage, "Show the scan in progress")
        } else if library.cleaning && router.current != .cleanup {
            working("Cleaning", "\(library.moveDone) of \(library.moveTotal)", .cleanup, "Show the cleanup in progress")
        }
    }
    private func working(_ title: String, _ detail: String, _ screen: Destination, _ spoken: String) -> some View {
        Button {
            router.go(screen)
        } label: {
            VStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text(title).font(Face.text(10, .bold))
                Text(detail).secondaryText(10).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }.frame(width: 84).contentShape(Rectangle())
        }.buttonStyle(.plain).help(spoken).accessibilityLabel(spoken).transition(.opacity)
    }
}

/// One place that listens to what happened and answers with a sound, so that the same event never sounds twice.
private struct Feedback: ViewModifier {
    @Environment(Router.self) private var router
    @Environment(LibraryModel.self) private var library
    @Environment(HeatMonitor.self) private var heat
    private var board: Soundboard { .shared }
    func body(content: Content) -> some View {
        content
            .onChange(of: router.current) { _, _ in board.play(.glide) }
            .onChange(of: library.busy) { _, busy in
                if busy {
                    board.play(.scanStart)
                } else {
                    board.play(library.status.cancelled ? .stop : library.errorText == nil ? .scanDone : .notice)
                }
            }
            .onChange(of: library.cleaning) { _, cleaning in
                if cleaning { board.play(.cleanStart) }
            }
            .onChange(of: library.report.count) { _, count in
                guard count > 0 else { return }
                board.play(library.report.contains { $0.state == .moved } ? .cleanDone : .notice)
            }
            .onChange(of: library.restoring) { _, restoring in
                if !restoring { board.play(library.report.contains { $0.state == .restored } ? .restore : .notice) }
            }
            .onChange(of: library.selected.count) { old, new in
                // The selection also empties when a scan or a cleanup begins. Only the person's own marks sound.
                if library.canReview { board.tap(new > old ? .mark : .unmark) }
            }
            .onChange(of: heat.reading?.state) { old, new in
                if let new, new >= .serious, new > (old ?? .nominal) { board.play(.notice) }
            }
    }
}

private struct NavItem: View {
    let screen: Destination
    let active: Bool
    let choose: () -> Void
    static let step: CGFloat = 64
    @State private var hovering = false
    @Environment(\.still) private var still
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                Image(systemName: screen.symbol).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? Ink.pink : hovering ? Ink.text : Ink.muted)
                    .scaleEffect(still ? 1 : active ? 1.1 : hovering ? 1.06 : 1)
                    .frame(width: 52, height: 34)
                Text(screen.rawValue).font(Face.text(11, active ? .bold : .medium)).lineLimit(1)
                    .foregroundStyle(active || hovering ? Ink.text : Ink.muted).steady()
            }.frame(width: 84, height: Self.step, alignment: .top).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .animation(still ? nil : Motion.touch, value: hovering)
        .help(screen.rawValue).accessibilityLabel(screen.rawValue)
        .accessibilityIdentifier("nav-" + screen.symbol)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
