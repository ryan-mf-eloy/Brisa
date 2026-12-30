import BrisaCore
import Combine
import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case processes = "Processes"
    case temperature = "Temperature"
    case health = "Health"
    case storage = "Storage"
    case cleanup = "Cleanup"
    case security = "Security"
    case network = "Network"
    case assistant = "Ask AI"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .processes: "cpu"
        case .temperature: "thermometer.medium"
        case .health: "heart"
        case .storage: "internaldrive"
        case .cleanup: "trash"
        case .security: "shield"
        case .network: "network"
        case .assistant: "sparkles"
        }
    }
}

@MainActor @Observable final class Router {
    var current: Destination = .overview
    var search = ""
    var processByCPU = false
    var everySensor = false
    var assistantPane = AssistantPane.chat
    var networkPane = NetworkPane.status
    var securityPane = SecurityPane.protection
    /// The sheet with what Brisa may do on this Mac.
    var permissions = false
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
    /// A question about another screen starts a conversation of its own. The one before waits in the history. With nobody
    /// to answer here, the same question can go to the app the person already uses.
    func ask(_ topic: Topic, question: String? = nil) {
        let talk = Engine.shared.talk
        if talk.history.keeps { talk.startNew() }
        talk.draft = question ?? topic.question
        assistantPane = .chat
        go(.assistant)
    }
    func show(_ pane: NetworkPane) {
        networkPane = pane
        go(.network)
    }
    func back() {
        if let item = previous.popLast() {
            current = item
            search = ""
        }
    }
}

/// An assistant opens the same program with the word "mcp" to read the Mac. In that case there is no interface.
@main enum Launch {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().first == "mcp" { BridgeHost.run() } else { BrisaApp.main() }
    }
}

struct BrisaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let router = Engine.shared.router
    private let monitor = Engine.shared.monitor
    private let library = Engine.shared.library
    private let heat = Engine.shared.heat
    @AppStorage(Soundboard.setting) private var sounds = true
    @AppStorage(Preference.menuBar) private var menuBar = true

    init() { _ = Face.register() }

    var body: some Scene {
        Window("Brisa", id: "main") {
            Shell().modifier(Surroundings()).frame(minWidth: 960, minHeight: 640)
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
                        router.current == .processes || (router.current == .cleanup && !library.cleaning)
                        || (router.current == .storage && library.hasResults)
                        || (router.current == .temperature && router.everySensor && heat.main != nil)
                    let conversations = router.current == .assistant && !Engine.shared.talk.history.list.isEmpty
                    if conversations { router.assistantPane = .chat } else if !searchable { router.go(.processes) }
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
        MenuBarExtra(isInserted: $menuBar) {
            MenuPanel().modifier(Surroundings())
        } label: {
            MenuLabel()
        }.menuBarExtraStyle(.window)
        Settings {
            Preferences().padding(26).frame(width: 340).background(Ink.background).foregroundStyle(Ink.text)
                .tint(Ink.pink).modifier(Surroundings())
        }
    }
}

/// What every window of the app shares.
private struct Surroundings: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(Engine.shared.router).environment(Engine.shared.monitor)
            .environment(Engine.shared.library).environment(Engine.shared.heat).environment(Engine.shared.network)
            .environment(Engine.shared.permissions).environment(Engine.shared.guide).environment(Engine.shared.speed).environment(Engine.shared.blocker)
            .environment(Engine.shared.guardian).environment(Engine.shared.talk).environment(Engine.shared.links)
            .environment(Engine.shared.alerts).environment(Engine.shared.health).environment(Engine.shared.sentinel)
            .environment(Engine.shared.seeker)
            .environment(\.locale, Fmt.locale).font(Face.text()).modifier(MotionSetting())
            .preferredColorScheme(.dark)
    }
}

private struct Shell: View {
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(HeatMonitor.self) private var heat
    @Environment(Guardian.self) private var guardian
    @Environment(\.still) private var still
    @Environment(\.openWindow) private var openWindow
    @State private var settings = false

    /// Screens that need to know what is running.
    private var listsProcesses: Bool { [.processes, .assistant].contains(router.current) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 92)
            Group {
                switch router.current {
                case .overview: Dashboard()
                case .processes: ProcessView()
                case .temperature: TemperatureView()
                case .health: HealthView()
                case .storage: StorageView()
                case .cleanup: CleanupView()
                case .security: SecurityView()
                case .network: NetworkView()
                case .assistant: AssistantView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .entrance().id(router.current)
        }
        .background(Ink.background)
        .overlay(alignment: .bottomLeading) { AlertToast().padding(.leading, 86).padding(.bottom, 16) }
        .foregroundStyle(Ink.text).tint(Ink.pink)
        .modifier(Feedback()).modifier(WorkFeedback())
        .modifier(PermissionSheet())
        .task(id: monitor.visible && listsProcesses) {
            await monitor.pollProcesses(active: monitor.visible && listsProcesses)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) {
            event in
            guard let window = event.object as? NSWindow, window.contentView != nil, window.title == "Brisa" else {
                return
            }
            Engine.shared.window = window.occlusionState.contains(.visible) && !window.isMiniaturized
        }
        .onDisappear {
            Engine.shared.window = false
            AppDelegate.dock(false)
        }
        .onAppear {
            Engine.shared.openMain = { [openWindow] in openWindow(id: "main") }
            Engine.shared.window = true
            AppDelegate.dock(true)
        }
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
            AlertBell()
            Button {
                settings.toggle()
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13)).foregroundStyle(Ink.muted.opacity(0.8))
                    .frame(width: 44, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Settings").accessibilityLabel("Settings").accessibilityIdentifier("settings")
                .popover(isPresented: $settings, arrowEdge: .trailing) {
                    Preferences().padding(20).frame(width: 300).foregroundStyle(Ink.text).background(Ink.panel)
                }
                .padding(.bottom, 14)
        }.animation(still ? nil : Motion.touch, value: router.current)
    }

    /// Long work stays visible, and one click away, on every screen.
    @ViewBuilder private var activity: some View {
        if library.busy && ![.storage, .cleanup].contains(router.current) {
            working("Scanning", Fmt.count(library.status.visited), .storage, "Show the scan in progress")
        } else if library.cleaning && router.current != .cleanup {
            working("Cleaning", "\(library.moveDone) of \(library.moveTotal)", .cleanup, "Show the cleanup in progress")
        } else if guardian.busy && router.current != .security {
            working("Checking", Fmt.count(guardian.count.seen), .security, "Show the malware scan in progress")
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
                let own = library.canReview || (!library.busy && !library.cleaning && library.report.isEmpty)
                if own { board.tap(new > old ? .mark : .unmark) }
            }
            .onChange(of: heat.reading?.state) { old, new in
                // With alerts on, the alert has the sound.
                if let new, new >= .serious, new > (old ?? .nominal), !Engine.shared.alerts.hears(.performance) {
                    board.play(.notice)
                }
            }
    }
}

/// The same, for the scan of malware and the test of speed.
private struct WorkFeedback: ViewModifier {
    @Environment(Guardian.self) private var guardian
    @Environment(SpeedTest.self) private var speed
    func body(content: Content) -> some View {
        content
            .onChange(of: guardian.busy) { _, busy in
                guard !guardian.unattended else { return }
                let end: Cue = guardian.stopped ? .stop : guardian.findings.isEmpty ? .scanDone : .notice
                Soundboard.shared.play(busy ? .scanStart : end)
            }
            .onChange(of: speed.running) { _, running in
                let end: Cue = speed.problem == nil ? .scanDone : .notice
                Soundboard.shared.play(running ? .scanStart : end)
            }
    }
}

private struct NavItem: View {
    let screen: Destination
    let active: Bool
    let choose: () -> Void
    static let step: CGFloat = 52
    @State private var hovering = false
    @Environment(\.still) private var still
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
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
