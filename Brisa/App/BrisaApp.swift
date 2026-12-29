import BrisaCore
import Combine
import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case overview = "Visão geral"
    case processes = "Processos"
    case temperature = "Temperatura"
    case storage = "Armazenamento"
    case cleanup = "Limpeza"
    case network = "Rede"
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

    var body: some Scene {
        Window("Brisa", id: "main") {
            Shell()
                .environment(router).environment(monitor).environment(library).environment(heat)
                .environment(\.locale, Locale(identifier: "pt_BR"))
                .preferredColorScheme(.dark)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Navegação") {
                ForEach(Array(Destination.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.rawValue) { router.go(screen) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
                }
                Divider()
                Button("Voltar") { router.back() }.keyboardShortcut("[").disabled(router.previous.isEmpty)
                Button("Buscar") {
                    // Screens without a list send the search to the processes.
                    let searchable =
                        router.current == .processes || (router.current == .cleanup && library.canReview)
                        || (router.current == .storage && library.hasResults)
                        || (router.current == .temperature && router.everySensor && heat.main != nil)
                    if !searchable { router.go(.processes) }
                    router.finding = true
                }.keyboardShortcut("f")
                Button("Atualizar leituras") {
                    Task {
                        await monitor.update()
                        await heat.update()
                        if router.current == .processes { await monitor.refreshProcesses() }
                    }
                }.keyboardShortcut("r")
            }
        }
    }
}

private struct Shell: View {
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @Environment(HeatMonitor.self) private var heat
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var space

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
            ForEach(Destination.allCases) { screen in
                NavItem(screen: screen, active: router.current == screen, space: space) { router.go(screen) }
            }
            Spacer()
            activity.padding(.bottom, 18)
        }.animation(still ? nil : .snappy(duration: 0.25), value: router.current)
    }

    /// Long work stays visible, and one click away, on every screen.
    @ViewBuilder private var activity: some View {
        if library.busy && router.current != .storage {
            working("Analisando", Fmt.count(library.status.visited), .storage, "Ver análise em andamento")
        } else if library.cleaning && router.current != .cleanup {
            working("Enviando", "\(Fmt.count(library.moveDone)) de \(Fmt.count(library.moveTotal))", .cleanup,
                "Ver envio à Lixeira")
        }
    }
    private func working(_ title: String, _ detail: String, _ screen: Destination, _ spoken: String) -> some View {
        Button {
            router.go(screen)
        } label: {
            VStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text(title).font(.system(size: 10, weight: .medium))
                Text(detail).secondaryText(10).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }.frame(width: 84).contentShape(Rectangle())
        }.buttonStyle(.plain).help(spoken).accessibilityLabel(spoken)
    }
}

private struct NavItem: View {
    let screen: Destination
    let active: Bool
    let space: Namespace.ID
    let choose: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                Image(systemName: screen.symbol).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? Ink.pink : hovering ? Ink.text : Ink.muted)
                    .frame(width: 52, height: 34)
                    .background {
                        if active {
                            Capsule().fill(Ink.track).matchedGeometryEffect(id: "active", in: space)
                        }
                    }
                Text(screen.rawValue).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(active || hovering ? Ink.text : Ink.muted)
            }.frame(width: 84, height: 58).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(screen.rawValue).accessibilityLabel(screen.rawValue)
        .accessibilityIdentifier("nav-" + screen.symbol)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
