import BrisaCore
import SwiftUI

/// The only list of what is connected, by company. Each line says what it gives: answers in the chat, or an app that reads
/// this Mac by itself.
struct ConnectionsView: View {
    @Environment(Talk.self) private var talk
    @Environment(Links.self) private var links
    @Environment(Router.self) private var router
    /// The line with the field for a key open.
    @State private var typing: ChatProvider?
    @State private var leaving: ChatProvider?
    @State private var copied: String?
    @State private var checking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                heading.padding(.bottom, 4).entrance()
                if let problem = talk.problem { warning(problem) }
                if let problem = links.problem { warning(problem) }
                ForEach(Array(Assistant.allCases.enumerated()), id: \.element) { index, company in
                    group(company).entrance(index + 1)
                }
                hand.entrance(4)
            }
        }.scrollIndicators(.never).onAppear { links.refresh() }
            .alert(
                "Take out the key of \(leaving?.rawValue ?? "")?",
                isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving
            ) { item in
                Button("Cancel", role: .cancel) {}
                Button("Disconnect", role: .destructive) { talk.forget(item) }
            } message: { _ in
                Text("It leaves the Keychain of this Mac. To connect again you need the key, or a new one.")
            }
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    Text("Your assistants").font(Face.display(26))
                    InfoTip(
                        """
                        Answers here: OpenAI lets other apps use a ChatGPT plan through Codex. Anthropic and Google do not \
                        allow it for theirs, so Claude and Gemini need a key, also when their apps are connected below. \
                        Keys stay in the Keychain of macOS.

                        Reads this Mac: the app asks Brisa for readings, through MCP, and can change nothing. You ask \
                        there, with your plan. One entry is written in its settings, a copy of the old file stays beside \
                        it, and Disconnect takes it out.
                        """)
                }
                Text("Who answers in the chat, and which apps can ask Brisa how this Mac is.").secondaryText(14)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if talk.scripted { Chip("Test data", symbol: "testtube.2", tint: Ink.gold) }
                if !talk.ready.isEmpty || links.list.contains(where: { $0.state == .on }) {
                    Button(checking ? "Checking…" : "Check all") { check() }.buttonStyle(ActionStyle(quiet: true)).disabled(checking)
                        .help("Tests what is connected, without sending a question").accessibilityIdentifier("check-all")
                }
                if talk.answers {
                    Button("Go to the chat") { router.assistantPane = .chat }.buttonStyle(ActionStyle(primary: true))
                        .accessibilityIdentifier("go-chat")
                }
            }
        }
    }

    private func check() {
        checking = true
        Task {
            await links.check()
            await talk.check()
            checking = false
            let good = links.proof?.problem == nil && talk.proofs.values.allSatisfy { $0.problem == nil }
            Soundboard.shared.play(good ? .scanDone : .notice)
        }
    }

    private func warning(_ text: String) -> some View {
        Note(text, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("connection-problem")
    }

    private func group(_ company: Assistant) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 9) {
                AssistantLogo(assistant: company, size: 40)
                Text(company.rawValue).font(Face.display(16)).accessibilityAddTraits(.isHeader)
            }.frame(width: 96, alignment: .leading).padding(.leading, 12).padding(.top, 10)
            VStack(spacing: 2) {
                ForEach(ChatProvider.allCases.filter { $0.assistant == company }) { item in
                    ProviderRow(item: item, typing: $typing) { leaving = item }
                }
                ForEach(links.list.filter { $0.connector.assistant == company }) { LinkRow(link: $0) }
            }
        }.padding(8).card()
    }

    /// For an app that is not in the list, or for those who prefer the Terminal.
    private var hand: some View {
        HStack(spacing: 4) {
            Text(copied.map { "Copied for \($0)" } ?? "Another app, or by hand").font(Face.text(12))
                .foregroundStyle(copied == nil ? Ink.muted : Ink.mint)
            InfoTip("Copies a command for Terminal, or the text that other apps with MCP accept in their settings.")
            Menu {
                Button("Command for Claude Code") { copy("Claude Code", Assistant.claude.command(links.program)) }
                Button("Command for Codex") { copy("Codex", Assistant.chatgpt.command(links.program)) }
                Button("Command for Gemini CLI") { copy("Gemini CLI", Assistant.gemini.command(links.program)) }
                Divider()
                Button("Settings for other apps") { copy("other apps", Assistant.settings(links.program)) }
            } label: {
                Text("Copy…")
            }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(ActionStyle(quiet: true)).fixedSize()
                .accessibilityLabel("Copy to connect by hand")
            Spacer(minLength: 0)
        }.padding(.horizontal, 12)
    }

    private func copy(_ name: String, _ value: String) {
        guard HandOver.copy(value) else { return }
        copied = name
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == name { copied = nil }
        }
    }
}
