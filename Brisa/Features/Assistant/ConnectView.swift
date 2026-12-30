import BrisaCore
import SwiftUI

/// One line of the list: what it is, what it gives and what can be done with it, always in the same places.
private struct ConnectionLine<Gives: View, Actions: View>: View {
    let name, status: String
    var tint = Ink.muted
    /// Dimmed when it is not on this Mac.
    var present = true
    @ViewBuilder let gives: () -> Gives
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Face.text(14, .bold)).foregroundStyle(present ? Ink.text : Ink.muted)
                Text(status).font(Face.text(12)).foregroundStyle(tint).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            gives().opacity(present ? 1 : 0.5).frame(width: 158, alignment: .leading)
            HStack(spacing: 0) { actions() }.frame(width: 188, alignment: .trailing)
        }.frame(minHeight: 54)
    }
}

/// The plan or the key of one company, which answers in the chat.
struct ProviderRow: View {
    @Environment(Talk.self) private var talk
    let item: ChatProvider
    @Binding var typing: ChatProvider?
    let leave: () -> Void
    @State private var key = ""

    private var ready: Bool { talk.ready.contains(item) }
    private var answering: Bool { ready && talk.provider == item }
    private var name: String { item == .plan ? "ChatGPT plan" : "API key" }
    private var spoken: String { item == .plan ? item.rawValue : item.rawValue + " API key" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ConnectionLine(name: name, status: status) { gives } actions: { actions }
            if typing == item { form.padding(.bottom, 14) }
        }.padding(.horizontal, 12).rowSurface().accessibilityElement(children: .contain)
    }

    private var status: String {
        if answering { return "Connected, and answers in the chat" }
        if ready { return "Connected" }
        guard item == .plan else { return "With a key of your own, billed by use" }
        if talk.signing { return "Finish the sign-in in the browser" }
        if talk.codex == nil { return talk.looked ? "Needs Codex, from OpenAI, on this Mac" : "Looking for Codex…" }
        return talk.signedIn ? "Codex is signed in with your plan" : "Codex is here. Sign in once with ChatGPT"
    }

    @ViewBuilder private var gives: some View {
        if ready && !answering {
            Button("Use in the chat") { talk.use(item) }.buttonStyle(ActionStyle())
                .accessibilityLabel("Use \(spoken) in the chat").accessibilityIdentifier("use-\(item)")
        } else {
            Chip(answering ? "Answers here" : "Can answer here", symbol: answering ? "checkmark.circle.fill" : "text.bubble", tint: answering ? Ink.pink : Ink.muted)
        }
    }

    @ViewBuilder private var actions: some View {
        if ready {
            if item.usesKey {
                Button(typing == item ? "Close" : "Change key") { toggle() }.buttonStyle(ActionStyle(quiet: true))
                    .accessibilityLabel("Change the key of " + item.rawValue).accessibilityIdentifier("chat-key-\(item)")
            }
            Button("Disconnect") { if item.usesKey { leave() } else { talk.forget(item) } }.buttonStyle(ActionStyle(quiet: true))
                .accessibilityLabel("Disconnect " + spoken).accessibilityIdentifier("leave-\(item)")
        } else if item.usesKey {
            Button(typing == item ? "Close" : "Connect") { toggle() }.buttonStyle(ActionStyle())
                .accessibilityLabel("Connect " + spoken).accessibilityIdentifier("chat-key-\(item)")
        } else if talk.codex == nil {
            if talk.looked {
                Button("Look again") { Task { await talk.look() } }.buttonStyle(ActionStyle(quiet: true))
                Button("Get Codex") { NSWorkspace.shared.open(URL(string: "https://openai.com/codex/")!) }.buttonStyle(ActionStyle())
            }
        } else if talk.signing {
            ProgressView().controlSize(.small)
            Button("Cancel") { talk.stopSigning() }.buttonStyle(ActionStyle(quiet: true))
        } else {
            Button(talk.signedIn ? "Connect" : "Sign in") { if talk.signedIn { talk.connectPlan() } else { talk.signIn() } }
                .buttonStyle(ActionStyle()).accessibilityLabel(talk.signedIn ? "Connect ChatGPT plan" : "Sign in to Codex with ChatGPT")
                .accessibilityIdentifier("connect-plan")
        }
    }

    private func toggle() {
        key = ""
        typing = typing == item ? nil : item
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SecureField("", text: $key, prompt: Text(verbatim: "")).textFieldStyle(.plain).font(Face.text(14))
                    .background(alignment: .leading) {
                        // The system draws its own placeholder too dark for this background.
                        if key.isEmpty { Text("Paste the key").secondaryText(14).accessibilityHidden(true) }
                    }.padding(.horizontal, 14).frame(height: 38).background(Ink.background, in: Capsule())
                    .onSubmit { connect() }.accessibilityLabel("Key of " + item.rawValue).accessibilityIdentifier("chat-key-field")
                Button(talk.connecting == item ? "Trying…" : "Connect") { connect() }.buttonStyle(ActionStyle(primary: true))
                    .disabled(key.isEmpty || talk.connecting != nil).accessibilityIdentifier("chat-key-connect")
                if let page = item.keyPage {
                    Button("Get a key") { NSWorkspace.shared.open(page) }.buttonStyle(LinkStyle())
                }
            }
            if let problem = talk.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("chat-problem")
            }
        }
    }

    private func connect() {
        guard !key.isEmpty else { return }
        let value = key
        Task {
            guard await talk.connect(item, key: value) else { return }
            Soundboard.shared.play(.scanDone)
            key = ""
            typing = nil
        }
    }
}

/// An app of the company that can ask Brisa how this Mac is.
struct LinkRow: View {
    @Environment(Links.self) private var links
    let link: Links.Link

    private var item: Connector { link.connector }
    private var on: Bool { link.state == .on }
    private var present: Bool { link.installed || link.state != .off }

    var body: some View {
        ConnectionLine(name: item.name, status: status, tint: links.changed == item ? Ink.mint : Ink.muted, present: present) {
            Chip(on ? "Reads this Mac" : "Can read this Mac", symbol: on ? "checkmark.circle.fill" : "eye", tint: on ? Ink.mint : Ink.muted)
        } actions: {
            if present {
                Button(verb) { set() }.buttonStyle(ActionStyle(quiet: on)).disabled(links.busy != nil)
                    .accessibilityLabel(on ? "Disconnect \(item.name)" : "Connect \(item.name)")
                    .accessibilityIdentifier("connect-\(item)")
            }
        }.padding(.horizontal, 12).rowSurface().accessibilityElement(children: .contain)
    }

    private func set() {
        Task {
            await links.set(item, !on)
            Soundboard.shared.play(links.problem == nil ? .scanDone : .notice)
        }
    }

    private var verb: String {
        if links.busy == item { return "One moment…" }
        switch link.state {
        case .on: return "Disconnect"
        case .moved: return "Connect again"
        case .off: return "Connect"
        }
    }

    private var status: String {
        if links.changed == item { return (on ? "Connected. " : "Disconnected. ") + item.next }
        switch link.state {
        case .on: return "Connected"
        case .moved: return "Connected to another copy of Brisa"
        case .off: return link.installed ? "Not connected" : "Not found on this Mac"
        }
    }
}
