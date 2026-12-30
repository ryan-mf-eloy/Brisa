import BrisaCore
import SwiftUI

/// Sites and addresses this Mac does not reach. One step: what is on the list is blocked, and the line at the bottom
/// says what happened when Brisa tried to open it.
struct BlockView: View {
    @Environment(Blocker.self) private var blocker
    @Environment(NetworkMonitor.self) private var network
    @Environment(Monitor.self) private var monitor
    @Environment(\.still) private var still
    @FocusState private var typing: Bool
    @State private var span = BlockSpan.always

    /// Addresses the connection needs to go on working.
    private var needed: [String] {
        guard let now = network.snapshot else { return [] }
        var list: [String] = now.dns
        list.append(contentsOf: now.outgoing)
        if let router = now.router { list.append(router) }
        for link in now.connections {
            list.append(contentsOf: link.ipv4)
            list.append(contentsOf: link.ipv6)
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            entry.entrance()
            if let problem = blocker.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("block-problem")
            }
            if blocker.unfinished && blocker.problem == nil {
                HStack(spacing: 12) {
                    Note("A part of the last list did not come out, so a site may still be blocked. Brisa tries again.", symbol: "exclamationmark.triangle", tint: Ink.gold)
                        .fixedSize().accessibilityIdentifier("block-unfinished")
                    Button("Try now") { Task { await blocker.repair() } }.buttonStyle(LinkStyle()).disabled(blocker.busy)
                }
            }
            if blocker.current.isEmpty {
                EmptyPane(
                    symbol: "hand.raised", title: blocker.unfinished ? "The list is empty" : "Nothing is blocked",
                    text: "Write a site or an address. macOS asks for your password, and Brisa checks that it closed.")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    if !blocker.current.sites.isEmpty { column("Sites", "globe", blocker.current.sites).entrance(1) }
                    if !blocker.current.addresses.isEmpty { column("Addresses", "number", blocker.current.addresses).entrance(2) }
                }.frame(maxHeight: .infinity)
                BlockTruth().entrance(3)
            }
        }.padding(.top, 18).animation(still ? nil : Motion.touch, value: blocker.current)
            .task(id: monitor.visible) {
                // The network may change under the list, and what is over leaves it.
                while monitor.visible && !Task.isCancelled {
                    await blocker.check()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
    }

    // MARK: What to block

    private var entry: some View {
        @Bindable var blocker = blocker
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised").foregroundStyle(Ink.muted)
                TextField("", text: $blocker.draft, prompt: Text(verbatim: "")).textFieldStyle(.plain)
                    .font(Face.text(15)).focused($typing).onSubmit(block).accessibilityLabel("Site or IP address")
                    .accessibilityIdentifier("block-field")
                    .background(alignment: .leading) {
                        if blocker.draft.isEmpty {
                            Text("example.com, 203.0.113.7 or 203.0.113.0/24").secondaryText(15).lineLimit(1).accessibilityHidden(true)
                        }
                    }
            }.padding(.horizontal, 16).frame(height: 46).background(Ink.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(typing ? Ink.pink : Color.clear, lineWidth: 1.5))
            PillMenu(label: "For how long", title: span.title) {
                Picker("For how long", selection: $span) {
                    ForEach(BlockSpan.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.inline)
            }.accessibilityIdentifier("block-span")
            Button(blocker.busy ? "One moment…" : "Block", action: block).buttonStyle(ActionStyle(primary: true))
                .disabled(blocker.draft.isEmpty || blocker.busy).accessibilityIdentifier("block-add")
            InfoTip(
                "It closes the site and everything below it, for every app and browser of this Mac, also after a restart. Popular sites bring their other domains, like “youtu.be” for YouTube. A VPN or Tor inside a browser may go around it."
            )
        }
    }

    private func block() {
        guard !blocker.draft.isEmpty && !blocker.busy else { return }
        Task {
            if await blocker.block(blocker.draft, for: span, needed: needed) { blocker.draft = "" }
            Soundboard.shared.play(blocker.problem == nil ? .scanDone : .notice)
            typing = true
        }
    }

    // MARK: What is blocked

    private func column(_ title: String, _ symbol: String, _ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                Text(title).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
                Text(Fmt.count(entries.count)).font(Face.text(13, .bold)).monospacedDigit()
                Spacer()
                if entries.count > 1 {
                    Button("Unblock all") { unblock(entries) }.buttonStyle(ActionStyle(quiet: true)).disabled(blocker.busy)
                }
            }.padding(.leading, 10).frame(height: 26)
            ScrollView {
                LazyVStack(spacing: 2) { ForEach(entries, id: \.self) { BlockRow(entry: $0, unblock: { unblock([$0]) }) } }
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(12).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).card()
    }

    private func unblock(_ entries: [String]) {
        Task {
            await blocker.unblock(entries)
            Soundboard.shared.play(blocker.problem == nil ? .restore : .notice)
        }
    }
}

private struct BlockRow: View {
    @Environment(Blocker.self) private var blocker
    let entry: String
    let unblock: (String) -> Void

    private var state: (word: String, color: Color) {
        if blocker.moving.contains(entry) { return ("Waiting for your password", Ink.gold) }
        switch blocker.report?.states[entry] {
        case .blocked: return ("Blocked", Ink.coral)
        case .partly: return ("Not in every browser", Ink.gold)
        case .open: return ("Still open", Ink.gold)
        case nil: return ("Checking…", Ink.muted)
        }
    }

    var body: some View {
        let state = state
        let others = BlockList.zones(entry).dropFirst()
        HStack(spacing: 10) {
            Circle().fill(state.color).frame(width: 8, height: 8)
            Text(entry).font(Face.text(14, .bold)).lineLimit(1).truncationMode(.middle).help(entry)
            if !others.isEmpty {
                Text("+\(others.count)").secondaryText(12).monospacedDigit().help("Also " + others.joined(separator: ", "))
                    .accessibilityLabel("and \(others.count) related domains")
            }
            if let end = blocker.current.ends[entry] {
                HStack(spacing: 5) {
                    Image(systemName: "timer").font(.system(size: 10, weight: .semibold))
                    Text(Self.until(end)).font(Face.text(12)).monospacedDigit()
                }.foregroundStyle(Ink.muted).lineLimit(1).fixedSize().accessibilityElement(children: .combine)
            }
            Spacer(minLength: 6)
            Text(state.word).secondaryText(12).lineLimit(1).fixedSize().accessibilityIdentifier("block-state-" + entry)
            Button("Unblock") { unblock(entry) }.buttonStyle(ActionStyle(quiet: true)).disabled(blocker.busy)
                .accessibilityLabel("Unblock " + entry)
        }.padding(.leading, 10).frame(height: 42).rowSurface().accessibilityElement(children: .contain)
    }

    static func until(_ end: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? end
        if end == midnight { return "Until tomorrow" }
        let time = String(Fmt.time(end).prefix(5))
        return end < midnight ? "Until " + time : "Until " + time + ", " + Fmt.date(end)
    }
}

/// One line with the result of the test and the one thing to do, if there is one.
private struct BlockTruth: View {
    @Environment(Blocker.self) private var blocker

    var body: some View {
        let advice = blocker.report?.advice
        HStack(spacing: 14) {
            Image(systemName: advice == nil ? "checkmark.shield" : "exclamationmark.triangle")
                .font(.system(size: 19, weight: .medium)).foregroundStyle(blocker.report == nil ? Ink.muted : advice == nil ? Ink.mint : Ink.gold)
                .frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title(advice)).font(Face.display(17)).lineLimit(1).accessibilityIdentifier("block-truth")
                    if advice == nil && blocker.report != nil {
                        InfoTip(
                            "Browsers say that the site cannot be reached, that a proxy does not answer or that there is no internet. It is only for what is blocked. Some sites, like YouTube, may still show a page that they saved in the browser, without their content."
                        )
                    }
                }
                Text(detail(advice)).secondaryText().fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if blocker.invented { Chip("Test data", symbol: "testtube.2", tint: Ink.gold).accessibilityIdentifier("test-data") }
            if let advice {
                Button(advice.button) { act(advice.action) }.buttonStyle(ActionStyle(primary: true)).disabled(blocker.busy)
                    .accessibilityIdentifier("block-action")
            }
            Button {
                Task { await blocker.check() }
            } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.muted)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(blocker.busy).help("Check again").accessibilityLabel("Check again")
        }.padding(.horizontal, 20).padding(.vertical, 14).frame(minHeight: 72).card(26)
            .accessibilityElement(children: .contain)
    }

    private func title(_ advice: BlockReport.Advice?) -> String {
        guard blocker.report != nil else { return "Checking…" }
        return advice?.title ?? "Nothing gets through"
    }
    private func detail(_ advice: BlockReport.Advice?) -> String {
        guard blocker.report != nil else { return "Brisa is trying to open what is on the list." }
        return advice?.text ?? "Brisa tried to open it at " + Fmt.time(blocker.checked) + "."
    }

    private func act(_ action: BlockReport.Action) {
        switch action {
        case .apply: Task { await blocker.repair() }
        case .reopen(let browsers): Task { await blocker.reopen(browsers) }
        case .network: open("com.apple.Network-Settings.extension")
        case .items: open("com.apple.LoginItems-Settings.extension")
        }
    }
    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}
