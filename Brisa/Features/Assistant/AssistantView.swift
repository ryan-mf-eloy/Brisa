import BrisaCore
import SwiftUI

extension Topic {
    var symbol: String {
        switch self {
        case .slow: "cpu"
        case .heat: "thermometer.medium"
        case .cleanup: "trash"
        case .network: "network"
        }
    }
}

extension Assistant {
    /// The app of the assistant, when it is installed. Otherwise its site opens in the browser.
    @MainActor var app: URL? {
        switch self {
        case .claude: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
        case .chatgpt: NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.chat")
        case .gemini: nil
        }
    }
}

/// The way from any screen to a question about it.
struct AskButton: View {
    @Environment(Router.self) private var router
    let topic: Topic
    var body: some View {
        Button {
            router.ask(topic)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(Ink.pink)
                Text("Ask AI")
            }
        }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("ask-\(topic)")
    }
}

enum AssistantPane { case chat, connections }

/// Two places: the conversation with its history, and everything that is connected.
struct AssistantView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(NetworkMonitor.self) private var network
    @Environment(Guardian.self) private var guardian
    @Environment(Talk.self) private var talk
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    @AppStorage("chatHistory") private var showsHistory = true

    private var hasHistory: Bool { !talk.history.list.isEmpty || talk.history.damaged > 0 }

    var body: some View {
        @Bindable var router = router
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Ask AI") {
                if router.assistantPane == .chat { tools }
                Segmented(
                    label: "Part of Ask AI", options: [(.chat, "Chat"), (.connections, "Connections")],
                    selection: $router.assistantPane)
            }
            switch router.assistantPane {
            case .chat:
                HStack(alignment: .top, spacing: 20) {
                    if hasHistory && showsHistory { HistoryView().frame(width: 236).transition(.opacity) }
                    ChatView()
                }.animation(still ? nil : Motion.flow, value: hasHistory && showsHistory)
            case .connections: ConnectionsView()
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 28)
        .task(id: monitor.visible) { if monitor.visible { await network.watch() } }
        .task {
            await talk.history.load()
            await talk.look()
            if guardian.shields.isEmpty { await guardian.readShields() }
        }
        .onChange(of: router.finding) { _, finding in if finding { showsHistory = true } }
    }

    @ViewBuilder private var tools: some View {
        if !talk.messages.isEmpty {
            Button {
                talk.startNew()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.pencil")
                    Text("New chat")
                }
            }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("chat-new")
        }
        if hasHistory {
            Button {
                showsHistory.toggle()
            } label: {
                Image(systemName: "sidebar.left").foregroundStyle(showsHistory ? Ink.text : Ink.muted)
            }.buttonStyle(ActionStyle(quiet: true)).help(showsHistory ? "Hide the history" : "Show the history")
                .accessibilityLabel(showsHistory ? "Hide the history" : "Show the history").accessibilityIdentifier("chat-history")
        }
    }
}

/// Takes the question to the app or the site of an assistant, where the plan of the person answers. Brisa never signs in
/// and never sees the account: it copies the text, and the person pastes it.
@MainActor enum HandOver {
    static func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
    static func open(_ assistant: Assistant) {
        if let app = assistant.app {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(assistant.site)
        }
    }
}

/// Who answers and with which model, from the field of the chat. It changes both, also in the middle of a conversation.
/// Every company is there: one that is not connected yet shows what is missing, and is connected without leaving the chat.
struct AnswerPicker: View {
    @Environment(Talk.self) private var talk
    @Environment(Router.self) private var router
    @Binding var open: Bool
    /// The company on show, when it is not the one that answers.
    @State private var looking: ChatProvider?

    private var title: String {
        guard let provider = talk.provider, !talk.silent else { return "Choose who answers" }
        let model = talk.model(provider)?.short(provider) ?? ""
        return provider.rawValue + (model.isEmpty ? "" : " · " + model)
    }
    private var seen: ChatProvider? { looking ?? talk.provider }

    var body: some View {
        Button {
            // Whoever went to the browser for a key comes back to the same company.
            if looking.map(talk.ready.contains) == true { looking = nil }
            open.toggle()
        } label: {
            HStack(spacing: 8) {
                if !talk.silent, let assistant = talk.provider?.assistant { AssistantLogo(assistant: assistant, size: 22) }
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
        }.buttonStyle(ActionStyle(quiet: !talk.silent)).help(talk.provider.flatMap { talk.chosen[$0] } ?? "")
            .accessibilityLabel("Who answers").accessibilityValue(title).accessibilityIdentifier("chat-who")
            .popover(isPresented: $open, arrowEdge: .top) { panel }
            // Codex says a moment later that it is there.
            .task(id: talk.answers ? talk.provider : nil) {
                if let provider = talk.provider { await talk.loadModels(provider) }
            }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Who answers").sectionTitle()
                Spacer()
                Button("Connections") {
                    open = false
                    router.assistantPane = .connections
                }.buttonStyle(LinkStyle()).accessibilityIdentifier("chat-connections")
            }
            HStack(spacing: 6) { ForEach(ChatProvider.allCases) { item in who(item) } }
            if let seen { details(seen) } else { Text("Choose one. Your question goes only there.").secondaryText() }
        }.padding(18).frame(width: 384).foregroundStyle(Ink.text).background(Ink.panel)
    }

    @ViewBuilder private func details(_ item: ChatProvider) -> some View {
        if talk.ready.contains(item) {
            models(item)
            if let model = talk.model(item), !model.levels.isEmpty { thinking(item, model) }
        } else if item.usesKey {
            // Connected, it answers at once, and its models take the place of the field.
            KeyForm(item: item).id(item)
        } else {
            Text(item.terms).secondaryText(12)
            HStack(spacing: 8) {
                Text(talk.planStatus).font(Face.text(13)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PlanButtons()
            }
        }
    }

    private func who(_ item: ChatProvider) -> some View {
        let ready = talk.ready.contains(item)
        let answering = ready && talk.provider == item
        return Button {
            looking = item
            talk.use(item)
        } label: {
            VStack(spacing: 4) {
                AssistantLogo(assistant: item.assistant, size: 30).opacity(ready ? 1 : 0.6)
                Text(item.rawValue).font(Face.text(11, .bold)).foregroundStyle(seen == item ? Ink.text : Ink.muted).lineLimit(1)
            }.frame(maxWidth: .infinity).frame(height: 66)
                .background(seen == item ? Ink.raised : Ink.track, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if answering || !ready {
                        Image(systemName: answering ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(answering ? Ink.pink : Ink.muted).padding(7)
                    }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(answering ? "Answers now" : ready ? "Connected" : "Not connected yet").accessibilityLabel(item.rawValue)
            .accessibilityValue(answering ? "answers now" : ready ? "connected" : "not connected")
            .accessibilityAddTraits(seen == item ? .isSelected : []).accessibilityIdentifier("who-\(item)")
    }

    @ViewBuilder private func models(_ item: ChatProvider) -> some View {
        if let list = talk.models[item] {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) { ForEach(list) { model in row(model, item).id(model.id) } }
                }.frame(height: min(264, CGFloat(list.count) * 50)).padding(.horizontal, -8)
                    .onAppear {
                        // A long list opens where the one of now is.
                        if let id = talk.chosen[item] { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
                    }
            }.id(item)
        } else if talk.listing.contains(item) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Asking which models you have…").secondaryText()
            }.frame(height: 44)
        } else if item == .plan {
            Text("This version of Codex chooses the model by itself. A newer one lets you choose here.").secondaryText()
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack {
                Text("The list of models did not arrive.").secondaryText()
                Spacer()
                Button("Try again") { Task { await talk.loadModels(item) } }.buttonStyle(LinkStyle())
            }
        }
    }

    /// The exact name is always one look away: under the name, or when the pointer rests on it.
    private func row(_ model: ChatModel, _ item: ChatProvider) -> some View {
        let active = talk.chosen[item] == model.id
        return Button {
            talk.choose(model.id, for: item)
            // As in a menu: the field behind it says at once who answers now.
            open = false
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.short(item)).font(Face.text(13, .bold))
                    Text(model.about ?? model.id).secondaryText(11)
                }.lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.pink).opacity(active ? 1 : 0)
            }.padding(.horizontal, 10).frame(height: 48).contentShape(Rectangle()).rowSurface(active: active)
        }.buttonStyle(.plain).help(model.id).accessibilityLabel(model.name).accessibilityHint(model.id)
            .accessibilityAddTraits(active ? .isSelected : []).accessibilityIdentifier("model-" + model.id)
    }

    private func thinking(_ item: ChatProvider, _ model: ChatModel) -> some View {
        HStack(spacing: 2) {
            Text("Thinking").secondaryText()
            InfoTip("How long the model thinks before it answers. Deeper answers take longer and use more of your plan or credit.")
            Spacer(minLength: 0)
            Segmented(
                label: "Thinking", options: model.levels.map { (value: Optional($0), title: $0.title) },
                selection: Binding(get: { talk.effort(item) }, set: { if let level = $0 { talk.choose(level, for: item) } }))
        }
    }
}

/// Places small views in lines, going to the next one when there is no room.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    private func place(_ width: CGFloat, _ views: Subviews, _ put: (Int, CGPoint, CGSize) -> Void) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for (index, view) in views.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            put(index, CGPoint(x: x, y: y), size)
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + line)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews) { _, _, _ in }
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = place(bounds.width, subviews) { index, point, size in
            subviews[index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(size))
        }
    }
}
