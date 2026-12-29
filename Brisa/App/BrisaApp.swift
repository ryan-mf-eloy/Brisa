import BrisaCore
import Combine
import SwiftUI

enum Destination: String, CaseIterable, Identifiable {
    case overview = "Visão geral"
    case processes = "Processos"
    case storage = "Armazenamento"
    case cleanup = "Limpeza"
    case network = "Rede"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .processes: "cpu"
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
    var previous: [Destination] = []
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

    var body: some Scene {
        Window("Brisa", id: "main") {
            Shell()
                .environment(router).environment(monitor).environment(library)
                .environment(\.locale, Locale(identifier: "pt_BR"))
                .preferredColorScheme(.dark)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Navegação") {
                ForEach(Array(Destination.allCases.enumerated()), id: \.element) { index, screen in
                    Button(screen.rawValue) { router.go(screen) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
                }
                Divider()
                Button("Atualizar leituras") { Task { await monitor.update() } }.keyboardShortcut("r")
            }
        }
    }
}

private struct Shell: View {
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @Environment(LibraryModel.self) private var library
    @FocusState private var searching: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Image("Breeze").resizable().scaledToFit().frame(width: 47, height: 47)
                    .frame(height: 88).accessibilityLabel("Brisa")
                Divider().padding(.bottom, 20)
                ForEach(Destination.allCases) { screen in
                    Button {
                        router.go(screen)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: screen.symbol).font(.system(size: 17, weight: .medium))
                                .frame(width: 44, height: 40)
                                .background(
                                    router.current == screen ? Ink.raised : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                                .overlay(alignment: .topTrailing) {
                                    if (screen == .storage && library.busy) || (screen == .cleanup && library.cleaning) {
                                        Circle().fill(Ink.mint).frame(width: 8, height: 8)
                                    }
                                }
                            Text(screen.rawValue).font(.system(size: 10, weight: .medium)).lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }.frame(width: 84).foregroundStyle(router.current == screen ? Ink.text : Ink.muted)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(screen.rawValue).accessibilityLabel(screen.rawValue)
                        .accessibilityIdentifier("nav-" + screen.symbol)
                        .accessibilityAddTraits(router.current == screen ? .isSelected : [])
                        .padding(.vertical, 6)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.open(
                        URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                } label: {
                    Image(systemName: "waveform.path.ecg").font(.title2).foregroundStyle(Ink.muted).frame(
                        width: 44, height: 44)
                }.buttonStyle(.plain).help("Abrir Monitor de Atividade").accessibilityLabel(
                    "Abrir Monitor de Atividade"
                )
                .padding(.bottom, 16)
            }.frame(width: 92)
            Divider()
            VStack(spacing: 0) {
                top
                Divider()
                HStack(spacing: 10) {
                    Button {
                        router.back()
                    } label: {
                        Image(systemName: "arrow.left")
                    }
                    .buttonStyle(.plain).disabled(router.previous.isEmpty).accessibilityLabel("Voltar")
                    Text("Brisa").foregroundStyle(Ink.muted)
                    Text("/").foregroundStyle(Ink.muted)
                    Text(router.current.rawValue).fontWeight(.semibold)
                    Spacer()
                    if library.busy && router.current != .storage {
                        Button("Ver análise em andamento") { router.go(.storage) }.buttonStyle(.plain)
                            .foregroundStyle(Ink.mint)
                    } else if library.cleaning && router.current != .cleanup {
                        Button("Ver envio à Lixeira") { router.go(.cleanup) }.buttonStyle(.plain)
                            .foregroundStyle(Ink.mint)
                    }
                }.padding(.horizontal, 24).frame(height: 56)
                Group {
                    switch router.current {
                    case .overview: Dashboard()
                    case .processes: ProcessView()
                    case .storage: StorageView()
                    case .cleanup: CleanupView()
                    case .network: NetworkView()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Ink.background).foregroundStyle(Ink.text).tint(Ink.pink)
        .task(id: monitor.visible) { await monitor.run() }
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

    private var top: some View {
        @Bindable var router = router
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField(placeholder, text: $router.search).textFieldStyle(.plain)
                    .focused($searching).onSubmit {
                        if router.current == .overview || router.current == .network
                            || (router.current == .storage && !library.hasResults)
                        {
                            let query = router.search.trimmingCharacters(in: .whitespaces)
                            guard !query.isEmpty else { return }
                            if let screen = Destination.allCases.first(where: {
                                $0.rawValue.localizedCaseInsensitiveContains(query)
                            }) {
                                router.go(screen)
                                router.search = ""
                            } else {
                                router.go(.processes)
                                router.search = query
                            }
                        }
                    }
                if !router.search.isEmpty {
                    Button {
                        router.search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).accessibilityLabel("Limpar busca")
                }
            }.padding(.horizontal, 11).frame(width: 324, height: 32)
                .background(Ink.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(searching ? Ink.pink : Color.clear))
            Button("Buscar") { searching = true }.keyboardShortcut("f").opacity(0).frame(width: 0)
                .accessibilityHidden(true)
            Spacer()
            if router.current == .overview || router.current == .processes {
                let time = router.current == .processes ? monitor.processesAt : monitor.reading?.id
                Text(Fmt.time(time)).secondaryText(12)
                Button {
                    Task {
                        await monitor.update()
                        if router.current == .processes { await monitor.refreshProcesses() }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain).help("Atualizar leituras").accessibilityLabel("Atualizar leituras")
            }
        }.frame(height: 56).padding(.horizontal, 24)
    }
    private var placeholder: String {
        switch router.current {
        case .processes: "Buscar nome ou PID"
        case .cleanup: "Buscar arquivo ou caminho"
        case .storage where library.hasResults: "Buscar neste nível"
        default: "Buscar seção ou processo e pressionar ↩"
        }
    }
}
