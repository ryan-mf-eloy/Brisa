import BrisaCore
import SwiftUI

/// One click for each assistant found on this Mac. From then on it can ask Brisa how the Mac is.
struct ConnectView: View {
    @Environment(Links.self) private var links
    @Environment(\.still) private var still
    @State private var copied: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 2) {
                            Text("Let your assistant see this Mac").font(Face.display(26))
                            InfoTip(
                                "Uses MCP, the way assistants open tools on this Mac. Brisa answers with load, processes, temperature and network, without addresses or file names. Only one entry is written in the settings of the assistant, a copy of the old file stays beside it, and Disconnect takes it out."
                            )
                        }
                        Text("Connect once. Then ask “How is my Mac?” in any conversation.").secondaryText(14)
                    }
                    Spacer(minLength: 0)
                    Chip("Read only", symbol: "eye", tint: Ink.mint)
                }.entrance()
                if let problem = links.problem {
                    Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold)
                }
                VStack(spacing: 2) {
                    ForEach(links.list) { link in row(link) }
                }.padding(8).card().entrance(1)
                hand.entrance(2)
            }
        }.scrollIndicators(.never).onAppear { links.refresh() }
    }

    private func row(_ link: Links.Link) -> some View {
        let item = link.connector
        let on = link.state == .on
        return HStack(spacing: 14) {
            AssistantLogo(assistant: item.assistant, size: 42).opacity(link.installed ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(Face.text(15, .bold)).foregroundStyle(link.installed ? Ink.text : Ink.muted)
                Text(status(link)).font(Face.text(12)).foregroundStyle(links.changed == item ? Ink.mint : Ink.muted)
            }
            Spacer(minLength: 8)
            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.mint).accessibilityLabel("Connected") }
            if link.installed || link.state != .off {
                Button(verb(link)) {
                    Task {
                        await links.set(item, !on)
                        Soundboard.shared.play(links.problem == nil ? .scanDone : .notice)
                    }
                }.buttonStyle(ActionStyle(primary: !on, quiet: on)).disabled(links.busy != nil)
                    .accessibilityLabel(on ? "Disconnect \(item.name)" : "Connect \(item.name)")
                    .accessibilityIdentifier("connect-\(item)")
            }
        }.padding(.horizontal, 12).frame(height: 66).rowSurface().accessibilityElement(children: .contain)
    }

    private func verb(_ link: Links.Link) -> String {
        if links.busy == link.connector { return "One moment…" }
        switch link.state {
        case .on: return "Disconnect"
        case .moved: return "Connect again"
        case .off: return "Connect"
        }
    }

    private func status(_ link: Links.Link) -> String {
        if links.changed == link.connector {
            let word = link.state == .on ? "Connected." : "Disconnected."
            return "\(word) \(link.connector.next)"
        }
        switch link.state {
        case .on: return "Connected"
        case .moved: return "Connected to another copy of Brisa"
        case .off: return link.installed ? "Not connected" : "Not found on this Mac"
        }
    }

    /// For an assistant in an unusual place, or for those who prefer the Terminal.
    private var hand: some View {
        HStack(spacing: 14) {
            Text("By hand").secondaryText(12)
            copy("Claude Code", Assistant.claude.command(links.program))
            copy("Codex", Assistant.chatgpt.command(links.program))
            copy("Gemini CLI", Assistant.gemini.command(links.program))
            copy("Other apps", Assistant.settings(links.program))
            InfoTip("Copies a command for Terminal, or the text that other apps with MCP accept in their settings.")
            Spacer(minLength: 0)
        }.padding(.horizontal, 10)
    }

    private func copy(_ title: String, _ value: String) -> some View {
        Button(copied == title ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(value, forType: .string) else { return }
            copied = title
            Task {
                try? await Task.sleep(for: .seconds(2))
                if copied == title { copied = nil }
            }
        }.buttonStyle(LinkStyle()).accessibilityLabel("Copy for " + title)
    }
}
