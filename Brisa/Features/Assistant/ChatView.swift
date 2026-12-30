import BrisaCore
import SwiftUI

/// A conversation about this Mac without leaving Brisa. The assistant reads and suggests. Only the person acts. Before
/// anybody answers here, the same field takes the question to the app the person already uses.
struct ChatView: View {
    @Environment(Talk.self) private var talk
    @Environment(Monitor.self) private var monitor
    @Environment(HeatMonitor.self) private var heat
    @Environment(NetworkMonitor.self) private var network
    @Environment(LibraryModel.self) private var library
    @Environment(Blocker.self) private var blocker
    @Environment(SpeedTest.self) private var speed
    @Environment(Guardian.self) private var guardian
    @Environment(Health.self) private var health
    @Environment(Alerts.self) private var alerts
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    @State private var showsReadings = false
    @State private var choosing = false
    @State private var ending: ProcessRow?
    @State private var copied: UUID?
    /// What happened to the text that was copied for another app.
    @State private var told: String?
    @FocusState private var typing: Bool

    private var reader: Reader {
        Reader(
            monitor: monitor, heat: heat, network: network, library: library, guardian: guardian, speed: speed,
            blocker: blocker, health: { health.summary }, alerts: { alerts.notes })
    }

    var body: some View {
        VStack(spacing: 14) {
            if talk.messages.isEmpty { welcome } else { conversation.id(talk.current.id) }
            notes
            field
        }
        .onChange(of: talk.current.id) { _, _ in told = nil }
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

    @ViewBuilder private var notes: some View {
        Group {
            if let problem = talk.problem ?? talk.history.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("chat-problem")
            } else if let told {
                Note(told, symbol: "checkmark.circle.fill", tint: Ink.mint).accessibilityIdentifier("chat-told")
            } else if let notice = talk.notice {
                Note(notice).accessibilityIdentifier("chat-notice")
            }
        }.frame(maxWidth: 784)
    }

    // MARK: Conversation

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindRest(symbol: "sparkles", tint: Ink.pink).frame(width: 230, height: 116).entrance()
            Text("Ask about this Mac").font(Face.display(30)).padding(.top, 22).entrance(1)
            Text(
                talk.nobody
                    ? "Connect an assistant to talk here, or ask in the app you already use."
                    : talk.silent ? "The one that answered is not connected now." : "Each question goes with the readings of the moment."
            )
                .secondaryText(14).multilineTextAlignment(.center).padding(.top, 4).entrance(1)
            if talk.nobody {
                Button("Connect an assistant") { router.assistantPane = .connections }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("chat-connect").padding(.top, 20).entrance(2)
            }
            FlowRow(spacing: 10) {
                ForEach(Topic.allCases) { topic in
                    Button { pick(topic) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: topic.symbol).foregroundStyle(Ink.pink)
                            Text(topic.question)
                        }
                    }.buttonStyle(ActionStyle()).accessibilityIdentifier("chat-\(topic)")
                }
            }.frame(maxWidth: 560).padding(.top, 26).entrance(3)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pick(_ topic: Topic) {
        if talk.silent { talk.draft = topic.question } else { ask(topic.question) }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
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
                .onAppear {
                    // An old conversation opens where it stopped.
                    if let last = talk.messages.last { DispatchQueue.main.async { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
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
                if let author = message.author {
                    AssistantLogo(assistant: author.provider.assistant, size: 32)
                } else {
                    TileIcon(symbol: "sparkles", size: 32)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if let author = message.author { signature(author) }
                    Text(Self.styled(message.text)).font(Face.text(14)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("chat-answer")
                    if !message.actions.isEmpty { suggestions(message.actions) }
                    Button {
                        copy(message)
                    } label: {
                        Label(copied == message.id ? "Copied" : "Copy", systemImage: copied == message.id ? "checkmark" : "doc.on.doc")
                            .font(Face.text(12)).foregroundStyle(copied == message.id ? Ink.mint : Ink.muted).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Copy the answer")
                }.padding(.top, message.author == nil ? 5 : 7)
                Spacer(minLength: 40)
            }
        }
    }

    /// Who gave this answer. It stays, whoever answers next.
    private func signature(_ author: ChatAuthor) -> some View {
        HStack(spacing: 7) {
            Text(author.provider.rawValue).font(Face.text(13, .bold))
            if !author.name.isEmpty { Text(author.name).secondaryText(12) }
        }.lineLimit(1).help(author.model).accessibilityElement(children: .combine).accessibilityIdentifier("chat-author")
    }

    private func suggestions(_ actions: [ChatAction]) -> some View {
        FlowRow(spacing: 8) {
            ForEach(actions, id: \.self) { action in
                Button { perform(action) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: action.symbol).foregroundStyle(Ink.pink)
                        Text(action.title)
                    }
                }.buttonStyle(ActionStyle())
            }
        }
    }

    private func copy(_ message: ChatMessage) {
        guard HandOver.copy(message.text.replacingOccurrences(of: "**", with: "")) else { return }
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
        case .health: router.go(.health)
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
        guard !talk.silent else {
            told = nil
            talk.draft = text
            // A question never goes to a company that the person did not choose.
            if talk.nobody { router.assistantPane = .connections } else { choosing = true }
            return
        }
        talk.ask(text) {
            await monitor.refreshProcesses()
            await heat.update()
            await network.update()
            return reader.text(talk.subjects)
        }
        typing = true
    }

    // MARK: Another app

    /// The text goes to the clipboard, never to the app: it is the person who pastes it there.
    private func handOver(_ assistant: Assistant?) {
        let last = talk.messages.last { $0.mine }?.text ?? ""
        guard HandOver.copy(reader.text(talk.subjects, question: talk.draft.isEmpty ? last : talk.draft)) else { return }
        withAnimation(still ? nil : Motion.touch) {
            told = "Copied. Paste it in \(assistant?.rawValue ?? "any app") with ⌘V."
        }
        Soundboard.shared.play(.glide)
        if let assistant { HandOver.open(assistant) }
    }

    private var elsewhere: some View {
        Menu {
            ForEach(Assistant.allCases) { item in
                Button(item.app == nil ? "\(item.rawValue), on its site" : "\(item.rawValue), in its app") { handOver(item) }
            }
            Divider()
            Button("Only copy the question and the readings") { handOver(nil) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                Text("Ask elsewhere")
            }
        }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(ActionStyle(quiet: true)).fixedSize()
            .accessibilityLabel("Ask in another app").accessibilityIdentifier("chat-elsewhere")
    }

    private var destinations: some View {
        HStack(spacing: 2) {
            Text("Ask in").secondaryText().padding(.leading, 10).padding(.trailing, 4)
            ForEach(Assistant.allCases) { item in
                Button { handOver(item) } label: {
                    HStack(spacing: 8) {
                        AssistantLogo(assistant: item, size: 22)
                        Text(item.rawValue)
                    }
                }.buttonStyle(ActionStyle(quiet: true)).help(item.app == nil ? "Opens the site" : "Opens the app")
                    .accessibilityIdentifier("send-\(item.rawValue.lowercased())")
            }
        }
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
                if !talk.silent {
                    send
                } else if talk.nobody && !talk.messages.isEmpty {
                    // Whoever answered this conversation is gone, and the welcome with its button is not here.
                    Button("Connect") { router.assistantPane = .connections }.buttonStyle(ActionStyle(primary: true))
                        .accessibilityLabel("Connect an assistant").accessibilityIdentifier("chat-connect")
                }
            }
            HStack(spacing: 2) {
                if talk.nobody { destinations } else { AnswerPicker(open: $choosing) }
                Button("What goes") { showsReadings.toggle() }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityIdentifier("chat-readings").popover(isPresented: $showsReadings, arrowEdge: .top) { shared }
                if !talk.nobody { elsewhere }
                Spacer(minLength: 0)
                if talk.scripted { Chip("Test data", symbol: "testtube.2", tint: Ink.gold) }
            }.padding(.horizontal, -8)
        }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 8).card(24).frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
    }

    private var send: some View {
        Button {
            if talk.busy { talk.stop() } else { ask(talk.draft) }
        } label: {
            Image(systemName: talk.busy ? "stop.fill" : "arrow.up").font(.system(size: 14, weight: .bold))
                .foregroundStyle(Ink.background).frame(width: 34, height: 34).background(Ink.pink, in: Circle())
        }.buttonStyle(.plain).disabled(!talk.busy && talk.draft.isEmpty).opacity(talk.busy || !talk.draft.isEmpty ? 1 : 0.4)
            .accessibilityLabel(talk.busy ? "Stop" : "Send").accessibilityIdentifier("chat-send")
    }

    private var after: String {
        if talk.nobody { return "The text is copied, and leaves only when you paste it." }
        return talk.history.keeps ? "The conversation itself is kept only on this Mac." : "The conversation is not kept."
    }

    /// Everything the provider receives besides the words of the person, exactly as it goes.
    private var shared: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Goes with each question").sectionTitle()
            FlowRow(spacing: 8) {
                ForEach(ReadingKind.allCases) { subject in
                    let on = talk.subjects.contains(subject)
                    Button {
                        if on { talk.subjects.remove(subject) } else { talk.subjects.insert(subject) }
                        Soundboard.shared.tap(on ? .unmark : .mark)
                    } label: {
                        HStack(spacing: 7) {
                            MarkBox(value: on ? .on : .off)
                            Text(subject.rawValue).font(Face.text(12, .medium)).foregroundStyle(on ? Ink.text : Ink.muted)
                        }.padding(.horizontal, 10).frame(height: 30).background(Ink.track, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(subject.rawValue).accessibilityValue(on ? "on" : "off")
                        .accessibilityAddTraits(.isToggle)
                }
            }
            ScrollView {
                Text(reader.text(talk.subjects)).font(Face.text(12)).foregroundStyle(Ink.muted).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("briefing")
            }.frame(height: 220)
            Text("File names, addresses and your name never go. " + after).secondaryText(12)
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
        case .health: "See battery and disks"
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
        case .health: "heart"
        case .storage: "internaldrive"
        case .cleanup: "trash"
        case .network: "network"
        case .speed: "speedometer"
        case .security: "shield"
        case .block: "hand.raised"
        }
    }
}
