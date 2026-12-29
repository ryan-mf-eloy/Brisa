import BrisaCore
import SwiftUI

/// A conversation about this Mac without leaving Brisa. The assistant reads and suggests. Only the person acts.
struct ChatView: View {
    @Environment(Talk.self) private var talk
    @Environment(Monitor.self) private var monitor
    @Environment(HeatMonitor.self) private var heat
    @Environment(NetworkMonitor.self) private var network
    @Environment(LibraryModel.self) private var library
    @Environment(Blocker.self) private var blocker
    @Environment(SpeedTest.self) private var speed
    @Environment(Guardian.self) private var guardian
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    @State private var choosing = false
    @State private var showsReadings = false
    @State private var subjects = Set(ReadingKind.allCases)
    @State private var ending: ProcessRow?
    @State private var copied: UUID?
    @FocusState private var typing: Bool

    private var readings: String {
        let reader = Reader(
            monitor: monitor, heat: heat, network: network, library: library, guardian: guardian, speed: speed,
            blocker: blocker)
        return Briefing.readings(
            ReadingKind.allCases.filter(subjects.contains).map { (subject: $0, lines: reader.lines($0)) },
            home: NSHomeDirectory(), user: NSUserName())
    }

    var body: some View {
        Group {
            if talk.provider == nil || choosing {
                ChatSetup(done: talk.provider == nil ? nil : { choosing = false })
            } else {
                VStack(spacing: 14) {
                    if talk.messages.isEmpty { welcome } else { conversation }
                    if let problem = talk.problem {
                        Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("chat-problem")
                    }
                    field
                }
            }
        }
        .task {
            await talk.look()
            if guardian.shields.isEmpty { await guardian.readShields() }
        }
        .task(id: talk.provider) { await talk.loadModels() }
        .alert(
            "Quit \(ending?.name ?? "")?", isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
            presenting: ending
        ) { row in
            Button("Cancel", role: .cancel) {}
            Button(StopWords(row: row, force: false).verb) { Task { await monitor.end(row) } }
        } message: { row in
            Text(StopWords(row: row, force: false).warning)
        }
    }

    // MARK: Conversation

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindRest(symbol: "sparkles", tint: Ink.pink).frame(width: 230, height: 116).entrance()
            Text("Ask about this Mac").font(Face.display(30)).padding(.top, 22).entrance(1)
            Text("Each question goes with the readings of the moment.").secondaryText(14).padding(.top, 4).entrance(1)
            FlowRow(spacing: 10) {
                ForEach(Topic.allCases) { topic in
                    Button { ask(topic.question) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: topic.symbol).foregroundStyle(Ink.pink)
                            Text(topic.question)
                        }
                    }.buttonStyle(ActionStyle()).accessibilityIdentifier("chat-\(topic)")
                }
            }.frame(maxWidth: 560).padding(.top, 26).entrance(2)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(talk.messages) { message in
                        bubble(message).id(message.id)
                    }
                    if talk.busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Reading this Mac and asking \(talk.provider?.rawValue ?? "")…").secondaryText()
                        }.id("busy").padding(.leading, 4)
                    }
                    if let notice = monitor.message {
                        Note(notice.text, symbol: notice.good ? "checkmark.circle" : "exclamationmark.triangle", tint: notice.good ? Ink.mint : Ink.gold)
                    }
                }.frame(maxWidth: 760).frame(maxWidth: .infinity).padding(.vertical, 8)
            }.scrollIndicators(.never)
                .onChange(of: talk.messages.count) { _, _ in
                    withAnimation(still ? nil : Motion.flow) {
                        if let last = talk.messages.last { proxy.scrollTo(talk.busy ? AnyHashable("busy") : AnyHashable(last.id), anchor: .bottom) }
                    }
                }
        }
    }

    @ViewBuilder private func bubble(_ message: ChatMessage) -> some View {
        if message.mine {
            HStack {
                Spacer(minLength: 90)
                Text(message.text).font(Face.text(14)).textSelection(.enabled).padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Ink.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                AssistantLogo(assistant: talk.provider?.assistant ?? .claude, size: 32)
                VStack(alignment: .leading, spacing: 12) {
                    Text(Self.styled(message.text)).font(Face.text(14)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("chat-answer")
                    if !message.actions.isEmpty {
                        FlowRow(spacing: 8) {
                            ForEach(message.actions, id: \.self) { action in
                                Button { perform(action) } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: action.symbol).foregroundStyle(Ink.pink)
                                        Text(action.title)
                                    }
                                }.buttonStyle(ActionStyle())
                            }
                        }
                    }
                    Button {
                        copy(message)
                    } label: {
                        Label(copied == message.id ? "Copied" : "Copy", systemImage: copied == message.id ? "checkmark" : "doc.on.doc")
                            .font(Face.text(12)).foregroundStyle(copied == message.id ? Ink.mint : Ink.muted).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Copy the answer")
                }.padding(.top, 5)
                Spacer(minLength: 40)
            }
        }
    }

    private func copy(_ message: ChatMessage) {
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(message.text.replacingOccurrences(of: "**", with: ""), forType: .string) else { return }
        copied = message.id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == message.id { copied = nil }
        }
    }

    /// Bold and italics, without links: an answer may not send the person anywhere.
    private static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var result = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        for run in result.runs where run.link != nil { result[run.range].link = nil }
        return result
    }

    private func perform(_ action: ChatAction) {
        switch action {
        case .processes: router.go(.processes)
        case .stop(let name):
            let row = monitor.rows.first { row in
                if case .protected = row.stop { return false }
                return row.name.caseInsensitiveCompare(name) == .orderedSame
            }
            if let row {
                ending = row
            } else {
                router.go(.processes)
                router.search = name
            }
        case .temperature: router.go(.temperature)
        case .storage: router.go(.storage)
        case .cleanup: router.go(.cleanup)
        case .network: router.show(.status)
        case .speed: router.show(.speed)
        case .security: router.go(.security)
        case .block(let entry):
            blocker.draft = entry
            router.show(.block)
        }
    }

    private func ask(_ text: String) {
        talk.ask(text) {
            await monitor.refreshProcesses()
            await heat.update()
            await network.update()
            return readings
        }
        typing = true
    }

    // MARK: Field

    private var field: some View {
        @Bindable var talk = talk
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("", text: $talk.draft, prompt: Text(verbatim: ""), axis: .vertical).textFieldStyle(.plain)
                    .lineLimit(1...5).font(Face.text(15)).focused($typing).onSubmit { ask(talk.draft) }
                    .accessibilityLabel("Your question").accessibilityIdentifier("chat-field")
                    .background(alignment: .leading) {
                        // The system draws its own placeholder too dark for this background.
                        if talk.draft.isEmpty { Text("Ask about this Mac").secondaryText(15).accessibilityHidden(true) }
                    }.padding(.vertical, 8)
                Button {
                    if talk.busy { talk.stop() } else { ask(talk.draft) }
                } label: {
                    Image(systemName: talk.busy ? "stop.fill" : "arrow.up").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Ink.background).frame(width: 34, height: 34).background(Ink.pink, in: Circle())
                }.buttonStyle(.plain).disabled(!talk.busy && talk.draft.isEmpty).opacity(talk.busy || !talk.draft.isEmpty ? 1 : 0.4)
                    .accessibilityLabel(talk.busy ? "Stop" : "Send").accessibilityIdentifier("chat-send")
            }
            HStack(spacing: 6) {
                provider
                Button("What goes") { showsReadings.toggle() }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityIdentifier("chat-readings").popover(isPresented: $showsReadings, arrowEdge: .top) { shared }
                if talk.scripted { Chip("Test data", symbol: "testtube.2", tint: Ink.gold) }
                Spacer(minLength: 0)
                if !talk.messages.isEmpty {
                    Button("New chat") { talk.clear() }.buttonStyle(ActionStyle(quiet: true)).accessibilityIdentifier("chat-clear")
                }
            }.padding(.horizontal, -8)
        }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 8).card(24).frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
    }

    private var provider: some View {
        Menu {
            ForEach(ChatProvider.allCases.filter(talk.ready.contains)) { item in
                Button(item.rawValue) { talk.use(item) }
            }
            if let current = talk.provider, let models = talk.models[current], !models.isEmpty {
                Divider()
                Picker("Model", selection: Binding(get: { talk.chosen[current] ?? "" }, set: { talk.choose($0, for: current) })) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
            }
            Divider()
            Button("Set up…") { choosing = true }
        } label: {
            HStack(spacing: 8) {
                if let assistant = talk.provider?.assistant { AssistantLogo(assistant: assistant, size: 22) }
                Text(talk.provider?.rawValue ?? "")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(ActionStyle(quiet: true)).fixedSize()
            .accessibilityLabel("Who answers").accessibilityValue(talk.provider?.rawValue ?? "")
    }

    /// Everything the provider receives besides the words of the person, exactly as it goes.
    private var shared: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Goes with each question").sectionTitle()
            FlowRow(spacing: 8) {
                ForEach(ReadingKind.allCases) { subject in
                    let on = subjects.contains(subject)
                    Button {
                        if on { subjects.remove(subject) } else { subjects.insert(subject) }
                    } label: {
                        HStack(spacing: 7) {
                            MarkBox(value: on ? .on : .off)
                            Text(subject.rawValue).font(Face.text(12, .medium))
                        }.padding(.horizontal, 10).frame(height: 30).background(Ink.track, in: Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(subject.rawValue).accessibilityValue(on ? "on" : "off")
                }
            }
            ScrollView {
                Text(readings).font(Face.text(12)).foregroundStyle(Ink.muted).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 220)
            Text("File names, addresses and your name never go. The conversation ends when you quit Brisa.").secondaryText(12)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 420).foregroundStyle(Ink.text).background(Ink.panel)
    }
}

extension ChatAction {
    var title: String {
        switch self {
        case .processes: "See processes"
        case .stop(let name): "Quit \(name)…"
        case .temperature: "See temperature"
        case .storage: "See storage"
        case .cleanup: "Find what can go"
        case .network: "See the network"
        case .speed: "Test the speed"
        case .security: "Look for malware"
        case .block(let entry): "Block \(entry)…"
        }
    }
    var symbol: String {
        switch self {
        case .processes: "cpu"
        case .stop: "xmark.circle"
        case .temperature: "thermometer.medium"
        case .storage: "internaldrive"
        case .cleanup: "trash"
        case .network: "network"
        case .speed: "speedometer"
        case .security: "shield"
        case .block: "hand.raised"
        }
    }
}

/// Who answers. A plan where the company lets other apps use it, and a key where it does not.
private struct ChatSetup: View {
    @Environment(Talk.self) private var talk
    /// Only when there is a conversation to go back to.
    let done: (() -> Void)?
    @State private var open: ChatProvider?
    @State private var key = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 2) {
                            Text("Who should answer?").font(Face.display(26))
                            InfoTip(
                                "OpenAI lets other apps use a ChatGPT plan through Codex. Anthropic and Google do not allow it for theirs, so Claude and Gemini need a key, which is billed apart from the plan. Your questions and the readings go straight to the one you choose. Keys stay in the Keychain of macOS."
                            )
                        }
                        Text("Use your ChatGPT plan, or a key of your own.").secondaryText(14)
                    }
                    Spacer()
                    if let done { Button("Back", action: done).buttonStyle(ActionStyle()) }
                }.entrance()
                if let problem = talk.problem {
                    Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("chat-problem")
                }
                VStack(spacing: 2) {
                    ForEach(ChatProvider.allCases) { item in row(item) }
                }.padding(8).card().entrance(1)
            }
        }.scrollIndicators(.never)
    }

    private func row(_ item: ChatProvider) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                AssistantLogo(assistant: item.assistant, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.rawValue).font(Face.text(15, .bold))
                    Text(status(item)).secondaryText(12)
                }
                Spacer(minLength: 8)
                actions(item)
            }.frame(height: 66)
            if open == item { form(item).padding(.leading, 56).padding(.bottom, 14) }
        }.padding(.horizontal, 12).rowSurface().accessibilityElement(children: .contain)
    }

    private func status(_ item: ChatProvider) -> String {
        if talk.provider == item { return "In use" }
        if talk.ready.contains(item) { return "Ready" }
        guard item == .plan else { return "With an API key, billed by use" }
        if talk.signing { return "Finish the sign-in in the browser" }
        return talk.codex == nil ? "Needs Codex, from OpenAI, on this Mac" : "Codex is here. Sign in once with ChatGPT"
    }

    @ViewBuilder private func actions(_ item: ChatProvider) -> some View {
        if talk.ready.contains(item) {
            if item.usesKey {
                Button("Remove key") { talk.forget(item) }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityLabel("Remove the key of " + item.rawValue)
            }
            Button("Use") {
                talk.use(item)
                done?()
            }.buttonStyle(ActionStyle(primary: true)).accessibilityLabel("Use " + item.rawValue)
        } else if item == .plan {
            if talk.codex == nil {
                Button("Look again") { Task { await talk.look() } }.buttonStyle(ActionStyle(quiet: true))
                Button("Get Codex") { NSWorkspace.shared.open(URL(string: "https://openai.com/codex/")!) }.buttonStyle(ActionStyle())
            } else if talk.signing {
                ProgressView().controlSize(.small)
                Button("Cancel") { talk.stopSigning() }.buttonStyle(ActionStyle(quiet: true))
            } else {
                Button("Sign in") { talk.signIn() }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityLabel("Sign in to Codex with ChatGPT")
            }
        } else {
            Button(open == item ? "Close" : "Add key") {
                key = ""
                open = open == item ? nil : item
            }.buttonStyle(ActionStyle()).accessibilityLabel("Add key of " + item.rawValue)
                .accessibilityIdentifier("chat-key-\(item)")
        }
    }

    private func form(_ item: ChatProvider) -> some View {
        HStack(spacing: 10) {
            SecureField("Paste the key", text: $key).textFieldStyle(.plain).font(Face.text(14)).padding(.horizontal, 14)
                .frame(height: 38).background(Ink.background, in: Capsule()).onSubmit { connect(item) }
                .accessibilityIdentifier("chat-key-field")
            Button(talk.connecting == item ? "Trying…" : "Connect") { connect(item) }.buttonStyle(ActionStyle(primary: true))
                .disabled(key.isEmpty || talk.connecting != nil).accessibilityIdentifier("chat-key-connect")
            if let page = item.keyPage {
                Button("Get a key") { NSWorkspace.shared.open(page) }.buttonStyle(LinkStyle())
            }
        }
    }

    private func connect(_ item: ChatProvider) {
        let value = key
        Task {
            guard await talk.connect(item, key: value) else { return }
            key = ""
            open = nil
            done?()
        }
    }
}
