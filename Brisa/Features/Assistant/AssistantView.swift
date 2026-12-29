import BrisaCore
import SwiftUI

extension Topic {
    var title: String {
        switch self {
        case .slow: "Slow Mac"
        case .heat: "Heat"
        case .cleanup: "Cleanup"
        case .network: "Connection"
        }
    }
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

/// Brings the readings to the assistant the person already pays for. Brisa never signs in, never sees the account and
/// sends nothing by itself: it writes the question, shows it in full and opens the assistant.
struct AssistantView: View {
    @Environment(Monitor.self) private var monitor
    @Environment(HeatMonitor.self) private var heat
    @Environment(NetworkMonitor.self) private var network
    @Environment(LibraryModel.self) private var library
    @Environment(Router.self) private var router
    @Environment(\.still) private var still
    @State private var question = ""
    @State private var subjects = Set<ReadingKind>()
    @State private var sent: Assistant?
    @State private var guide = Assistant.claude
    @State private var copied: String?

    private var text: String {
        let reader = Reader(monitor: monitor, heat: heat, network: network, library: library)
        return Briefing.compose(
            question: question,
            facts: ReadingKind.allCases.filter(subjects.contains).map { (subject: $0, lines: reader.lines($0)) },
            home: NSHomeDirectory(), user: NSUserName())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageHeader(title: "Ask AI") {
                Chip("Uses your own account", symbol: "person.crop.circle", tint: Ink.mint)
            }
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        topics.entrance(1)
                        field.entrance(2)
                        choices.entrance(3)
                        preview.entrance(4)
                    }
                    ScrollView {
                        VStack(spacing: 16) {
                            destinations.entrance(2)
                            live.entrance(3)
                        }
                    }.scrollIndicators(.never).frame(width: geo.size.width >= 940 ? 340 : 296)
                }
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 28)
        .onAppear { open(router.topic, question: router.question) }
        .task(id: monitor.visible) { if monitor.visible { await network.watch() } }
    }

    private func open(_ topic: Topic, question: String? = nil) {
        router.topic = topic
        self.question = question ?? topic.question
        subjects = topic.facts
        router.question = nil
        sent = nil
    }

    // MARK: The question

    private var topics: some View {
        HStack(spacing: 10) {
            ForEach(Topic.allCases) { topic in
                let active = router.topic == topic
                Button {
                    withAnimation(still ? nil : Motion.touch) { open(topic) }
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: topic.symbol).font(.system(size: 16, weight: .medium))
                            .foregroundStyle(active ? Ink.background : Ink.muted).frame(width: 40, height: 40)
                            .background(active ? Ink.pink : Ink.track, in: Circle())
                        Text(topic.title).font(Face.text(13, .bold)).lineLimit(1)
                    }.padding(.vertical, 14).frame(maxWidth: .infinity).card(18)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Ink.pink, lineWidth: 2)
                                .opacity(active ? 1 : 0)
                        ).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(topic.title).accessibilityHint(topic.question)
                    .accessibilityAddTraits(active ? .isSelected : []).accessibilityIdentifier("topic-\(topic)")
            }
        }
    }

    private var field: some View {
        TextField("Your question", text: $question, axis: .vertical).textFieldStyle(.plain).lineLimit(1...3)
            .font(Face.display(19)).padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading).card(18).accessibilityIdentifier("question")
    }

    private var choices: some View {
        FlowRow(spacing: 8) {
            ForEach(ReadingKind.allCases) { subject in
                let on = subjects.contains(subject)
                Button {
                    if on { subjects.remove(subject) } else { subjects.insert(subject) }
                    Soundboard.shared.tap(on ? .unmark : .mark)
                } label: {
                    HStack(spacing: 7) {
                        MarkBox(value: on ? .on : .off)
                        Text(subject.rawValue).font(Face.text(12, .medium)).foregroundStyle(on ? Ink.text : Ink.muted)
                    }.padding(.horizontal, 11).frame(height: 32).background(Ink.panel, in: Capsule())
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityLabel(subject.rawValue).accessibilityValue(on ? "on" : "off")
                    .accessibilityAddTraits(.isToggle)
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                Text("This is all that goes").font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
                InfoTip(
                    "File names, addresses, your name and your account are never in the text. The names of the processes are, when you leave them in."
                )
                Spacer(minLength: 0)
                copy("Copy", text, "question")
            }
            ScrollView {
                Text(text).font(Face.text(12)).foregroundStyle(Ink.muted).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("briefing")
            }
        }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    // MARK: Where it goes

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ask with").font(Face.text(14, .medium)).foregroundStyle(Ink.muted).padding(.leading, 10)
                .padding(.bottom, 4)
            ForEach(Assistant.allCases) { assistant in
                Button {
                    send(to: assistant)
                } label: {
                    HStack(spacing: 12) {
                        if let app = assistant.app {
                            AppIcon(info: AppInfo.at(app.path), size: 36)
                        } else {
                            TileIcon(symbol: "globe", size: 36).foregroundStyle(Ink.muted)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(assistant.rawValue).font(Face.text(14, .bold))
                            Text(assistant.app == nil ? "Opens the site" : "Opens the app").secondaryText(12)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Ink.pink)
                    }.padding(.horizontal, 10).frame(height: 54).contentShape(Rectangle()).rowSurface()
                }.buttonStyle(.plain).disabled(subjects.isEmpty && question.isEmpty)
                    .accessibilityIdentifier("send-\(assistant.rawValue.lowercased())")
            }
            if let sent {
                Label("Copied. Paste it in \(sent.rawValue) with ⌘V", systemImage: "checkmark.circle.fill")
                    .font(Face.text(12, .medium)).foregroundStyle(Ink.mint).padding(.horizontal, 10).padding(.top, 6)
                    .transition(.opacity)
            }
        }.padding(10).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func send(to assistant: Assistant) {
        guard put(text) else { return }
        Soundboard.shared.play(.glide)
        withAnimation(still ? nil : Motion.touch) { sent = assistant }
        if let app = assistant.app {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(assistant.site)
        }
    }

    /// The other direction: the assistant asks Brisa. The person runs one command, once.
    private var live: some View {
        let program = Bundle.main.executablePath ?? "/Applications/Brisa.app/Contents/MacOS/Brisa"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                Text("Live readings").sectionTitle()
                InfoTip(
                    "Uses MCP, the way assistants open tools on this Mac. Brisa answers with load, processes, temperature and network, without addresses or file names. No tool can stop, move or change anything. Keep Brisa in the same folder, or run the command again."
                )
                Spacer(minLength: 0)
                Chip("Read only", symbol: "eye", tint: Ink.mint)
            }
            Text("Let your assistant ask Brisa how the Mac is. Run this once in Terminal.").secondaryText(13)
                .fixedSize(horizontal: false, vertical: true)
            Segmented(label: "Assistant", options: Assistant.allCases.map { ($0, $0.rawValue) }, selection: $guide)
            Text(guide.command(program)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("live-command")
            HStack(spacing: 14) {
                copy("Copy command", guide.command(program), "command")
                if guide == .claude { copy("For the Claude app", Assistant.settings(program), "settings") }
            }
            Text(note).secondaryText(12).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var note: String {
        switch guide {
        case .claude: "The command is for Claude Code. The Claude app takes the second text in Settings, Developer."
        case .chatgpt: "Needs the Codex command. The ChatGPT app shares the same list of tools."
        case .gemini: "Needs the Gemini command, which Google keeps for some plans only."
        }
    }

    private func copy(_ title: String, _ value: String, _ id: String) -> some View {
        Button(copied == id ? "Copied" : title) {
            guard put(value) else { return }
            copied = id
            Task {
                try? await Task.sleep(for: .seconds(2))
                if copied == id { copied = nil }
            }
        }.buttonStyle(LinkStyle()).accessibilityIdentifier("copy-" + id)
    }

    private func put(_ value: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(value, forType: .string)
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
