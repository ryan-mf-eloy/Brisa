import BrisaCore
import SwiftUI

/// Sites and addresses this Mac does not reach. The list is prepared first and applied once, with one password.
struct BlockView: View {
    @Environment(Blocker.self) private var blocker
    @Environment(NetworkMonitor.self) private var network
    @Environment(\.still) private var still
    @FocusState private var typing: Bool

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
        @Bindable var blocker = blocker
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "hand.raised").foregroundStyle(Ink.muted)
                    TextField("", text: $blocker.draft, prompt: Text(verbatim: "")).textFieldStyle(.plain)
                        .font(Face.text(15)).focused($typing).onSubmit(add).accessibilityLabel("Site or IP address")
                        .accessibilityIdentifier("block-field")
                        .background(alignment: .leading) {
                            if blocker.draft.isEmpty {
                                Text("example.com, 203.0.113.7 or 203.0.113.0/24").secondaryText(15).accessibilityHidden(true)
                            }
                        }
                }.padding(.horizontal, 16).frame(height: 46).background(Ink.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(typing ? Ink.pink : Color.clear, lineWidth: 1.5))
                Button("Add", action: add).buttonStyle(ActionStyle()).disabled(blocker.draft.isEmpty)
                    .accessibilityIdentifier("block-add")
                InfoTip(
                    "Works for every app and browser on this Mac. A site covers its usual names, like “www” and “m”, and the ones known for popular sites. It may cover others only if you add them. iCloud Private Relay, a VPN or a proxy may go around it. If a site is still open after you apply, quit the browser and open it again."
                )
            }.entrance()
            if let problem = blocker.problem {
                Note(problem, symbol: "exclamationmark.triangle", tint: Ink.gold).accessibilityIdentifier("block-problem")
            }
            if blocker.current.isEmpty && blocker.wanted.isEmpty {
                EmptyPane(
                    symbol: "hand.raised", title: "Nothing is blocked",
                    text: "Add a site or an address. macOS asks for your password when you apply.")
            } else {
                HStack(alignment: .top, spacing: 16) {
                    column("Sites", "globe", blocker.current.sites, blocker.wanted.sites).entrance(1)
                    column("Addresses", "number", blocker.current.addresses, blocker.wanted.addresses).entrance(2)
                }.frame(maxHeight: .infinity)
            }
            if blocker.changed || blocker.busy { footer.transition(.opacity) }
        }.padding(.top, 18).animation(still ? nil : Motion.touch, value: blocker.changed)
            .onAppear { blocker.refresh() }
    }

    private func add() {
        if blocker.add(blocker.draft, needed: needed) { blocker.draft = "" }
        typing = true
    }

    private func column(_ title: String, _ symbol: String, _ current: [String], _ wanted: [String]) -> some View {
        let all = Array(Set(current + wanted)).sorted()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
                Text(title).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
                Spacer()
                Text(Fmt.count(wanted.count)).font(Face.text(13, .bold)).monospacedDigit()
            }.padding(.horizontal, 10)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(all, id: \.self) { row($0, site: title == "Sites", now: current.contains($0), next: wanted.contains($0)) }
                }
            }
        }.padding(12).padding(.top, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).card()
    }

    private func row(_ entry: String, site: Bool, now: Bool, next: Bool) -> some View {
        let state = next ? (now ? "Blocked" : "Will be blocked") : "Will open again"
        let color = next ? (now ? Ink.coral : Ink.gold) : Ink.mint
        return HStack(spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(entry).font(Face.text(14, .bold)).strikethrough(!next, color: Ink.muted).lineLimit(1).truncationMode(.middle)
                .help(entry)
            if site {
                let others = BlockList.others(entry)
                Text("+\(others.count)").secondaryText(12).monospacedDigit().help("Also " + others.joined(separator: ", "))
                    .accessibilityLabel("and \(others.count) related names")
            }
            Spacer(minLength: 6)
            Text(state).secondaryText(12)
            Button {
                if next { blocker.remove(entry) } else { _ = blocker.add(entry, needed: []) }
            } label: {
                Image(systemName: next ? "xmark" : "arrow.uturn.backward").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Ink.muted).frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(next ? "Unblock \(entry)" : "Keep \(entry) blocked")
        }.padding(.horizontal, 10).frame(height: 42).rowSurface().accessibilityElement(children: .contain)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Text(blocker.changes == 1 ? "1 change" : Fmt.count(blocker.changes) + " changes").font(Face.display(20))
            Text("Not applied yet").secondaryText()
            Spacer()
            Button("Discard") { blocker.revert() }.buttonStyle(ActionStyle(quiet: true)).disabled(blocker.busy)
            Button(blocker.busy ? "Applying…" : "Apply") {
                Task {
                    await blocker.apply()
                    Soundboard.shared.play(blocker.problem == nil ? .scanDone : .notice)
                }
            }.buttonStyle(ActionStyle(primary: true)).disabled(blocker.busy).accessibilityIdentifier("block-apply")
        }.padding(.horizontal, 18).frame(height: 64).card(32)
    }
}
