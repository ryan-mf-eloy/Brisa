import BrisaCore
import SwiftUI

enum NetworkPane { case status, speed, block }

struct NetworkView: View {
    @Environment(NetworkMonitor.self) private var network
    @Environment(Router.self) private var router
    @Environment(Monitor.self) private var monitor
    @State private var timeout = false
    @State private var attempt = 0

    var body: some View {
        @Bindable var router = router
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Network") {
                Segmented(
                    label: "Network", options: [(.status, "Status"), (.speed, "Speed test"), (.block, "Block")],
                    selection: $router.networkPane)
                AskButton(topic: .network)
                Button("Network Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(ActionStyle())
            }
            if router.networkPane == .speed {
                SpeedView()
            } else if router.networkPane == .block {
                BlockView()
            } else if let route = network.route, let now = network.snapshot {
                NetworkStatus(route: route, now: now)
            } else if timeout {
                EmptyPane(
                    symbol: "network", title: "No answer from macOS", text: "It has not reported a route yet.",
                    tint: Ink.gold
                ) {
                    Button("Try again") {
                        network.restart()
                        attempt += 1
                    }.buttonStyle(ActionStyle(primary: true))
                }
            } else {
                ProgressView("Looking for the route…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 32).padding(.bottom, 28)
            .task(id: monitor.visible) { if monitor.visible { await network.watch() } }
            .task(id: monitor.visible ? attempt : -1) {
                timeout = false
                guard monitor.visible else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled && network.route == nil { timeout = true }
            }
    }
}

private struct NetworkStatus: View {
    @Environment(NetworkMonitor.self) private var network
    let route: Route
    let now: NetworkSnapshot
    private var open: Bool { route.state == .available }
    private var tunnel: Tunnel? { now.tunnels.first }
    private var link: String { now.physical?.title ?? route.interface }

    var body: some View {
        GeometryReader { geo in
            let tall = geo.size.height > 620
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero(geo.size.width).frame(height: tall ? 190 : 140)
                    let tips = route.state.guidance(expensive: route.costly, constrained: route.restricted, dns: route.dns)
                    ForEach(tips, id: \.self) { Note($0, symbol: "lightbulb", tint: Ink.gold) }
                    HStack(spacing: 16) {
                        SpeedCard(traffic: network.traffic, primary: now.physical).entrance(2)
                        AddressCard(now: now, tunnel: tunnel).frame(width: min(420, geo.size.width * 0.42)).entrance(3)
                    }.frame(height: tall ? 300 : 268)
                    HStack(spacing: 16) {
                        vpn.entrance(4)
                        if let radio = now.radio { RadioCard(radio: radio).entrance(5) }
                        traits.entrance(6)
                    }.frame(height: 104)
                }
            }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        }
    }

    // MARK: The way out

    private var title: String {
        switch route.state {
        case .available: "Connected"
        case .offline: "Offline"
        case .requiresConnection: "Sign-in needed"
        case .unknown: "Unknown"
        }
    }

    private func hero(_ width: CGFloat) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Face.display(44)).foregroundStyle(open ? Ink.text : Ink.gold).lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 2) {
                    Text(link + " · " + Fmt.time(now.time)).secondaryText(14).monospacedDigit().lineLimit(1)
                    InfoTip(
                        "Brisa only reads what macOS reports and sends nothing. A route does not prove that the internet answers, or how fast it is."
                    )
                }
            }.frame(width: max(220, width * 0.28), alignment: .leading).entrance()
            HStack(spacing: 0) {
                node("laptopcomputer", "This Mac", true)
                WindLink(open: open)
                if let tunnel {
                    node("lock.shield.fill", tunnel.name ?? "VPN", open, tint: tunnel.whole ? Ink.violet : Ink.sky)
                    WindLink(open: open)
                }
                node(now.physical?.kind.symbol ?? route.symbol, link, open)
                WindLink(open: open)
                node("globe", "Network", open)
            }.frame(maxWidth: .infinity).entrance(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "This Mac, \(tunnel.map { ($0.name ?? "VPN") + ", " } ?? "")\(link), \(open ? "route available" : "no route")")
        }
    }

    private func node(_ symbol: String, _ text: String, _ lit: Bool, tint: Color = Ink.mint) -> some View {
        VStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 24, weight: .regular))
                .foregroundStyle(lit ? Ink.background : Ink.muted).frame(width: 68, height: 68)
                .background(lit ? tint : Ink.track, in: Circle())
            Text(text).font(Face.text(13, .bold)).foregroundStyle(lit ? Ink.text : Ink.muted).lineLimit(1)
                .truncationMode(.middle)
        }.frame(width: 92)
    }

    // MARK: Small panels

    private var vpn: some View {
        HStack(spacing: 14) {
            Image(systemName: tunnel == nil ? "shield.slash" : "lock.shield.fill").font(.system(size: 20))
                .foregroundStyle(tunnel == nil ? Ink.muted : Ink.background).frame(width: 46, height: 46)
                .background(tunnel == nil ? Ink.track : Ink.violet, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(tunnel.map { $0.name ?? "VPN on" } ?? "No VPN").font(Face.display(18)).lineLimit(1)
                Text(
                    tunnel.map { $0.whole ? "All traffic goes through it" : "Only some addresses use it" }
                        ?? "Traffic goes straight out"
                ).secondaryText(12).lineLimit(2)
            }
            Spacer(minLength: 0)
            InfoTip(
                "A VPN shows as a tunnel with an address of its own. iCloud Private Relay and proxies inside a browser are not VPNs, and macOS does not show them here."
            )
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).card()
            .accessibilityElement(children: .contain).accessibilityIdentifier("vpn")
    }

    private var traits: some View {
        let list: [(String, Bool, Color)] = [
            ("IPv4", open && route.ipv4, Ink.mint), ("IPv6", open && route.ipv6, Ink.mint),
            ("DNS", open && route.dns, Ink.mint), ("Metered", route.costly, Ink.gold),
            ("Low Data", route.restricted, Ink.gold),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 9) {
            ForEach(list, id: \.0) { name, on, color in
                HStack(spacing: 7) {
                    Circle().fill(on ? color : Ink.raised).frame(width: 8, height: 8)
                    Text(name).font(Face.text(12, .medium)).foregroundStyle(on ? Ink.text : Ink.muted).lineLimit(1)
                }.accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(on ? "yes" : "no")
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }
}

/// Download and upload in the same scale, with the last two minutes behind them.
private struct SpeedCard: View {
    let traffic: [Traffic]
    let primary: Connection?
    var body: some View {
        let last = traffic.last
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 32) {
                Stat(title: "Download", value: last.map { Fmt.rate($0.down) } ?? "—", tint: Ink.mint, size: 28)
                Stat(title: "Upload", value: last.map { Fmt.rate($0.up) } ?? "—", tint: Ink.violet, size: 28)
                Spacer(minLength: 0)
            }
            if traffic.count > 1 {
                plot
            } else {
                Text("Collecting samples").secondaryText(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let primary {
                HStack(spacing: 18) {
                    Text("Since the Mac started").secondaryText(12)
                    Spacer(minLength: 0)
                    total("arrow.down", primary.received)
                    total("arrow.up", primary.sent)
                }.lineLimit(1)
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
            .accessibilityElement(children: .contain).accessibilityIdentifier("speed")
    }

    private func total(_ symbol: String, _ bytes: UInt64) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
            Text(Fmt.bytes(Int64(clamping: bytes))).font(Face.text(12, .bold)).monospacedDigit()
        }
    }

    private var plot: some View {
        let top = CGFloat(max(20_000, traffic.map { max($0.down, $0.up) }.max() ?? 0)) * 1.1
        let end = CGFloat(traffic.last?.id.timeIntervalSinceReferenceDate ?? 1)
        let start = CGFloat(traffic.first?.id.timeIntervalSinceReferenceDate ?? 0)
        func samples(_ value: (Traffic) -> Double) -> [CGPoint] {
            traffic.map { CGPoint(x: $0.id.timeIntervalSinceReferenceDate, y: value($0)) }
        }
        let down = samples(\.down)
        let up = samples(\.up)
        let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        return ZStack {
            HistoryCurve(samples: down, top: top, filled: true, span: start...max(end, start))
                .fill(LinearGradient(colors: [Ink.mint.opacity(0.24), Ink.mint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            HistoryCurve(samples: down, top: top, filled: false, span: start...max(end, start)).stroke(Ink.mint, style: style)
            HistoryCurve(samples: up, top: top, filled: false, span: start...max(end, start)).stroke(Ink.violet, style: style)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Speed history").accessibilityAddTraits(.isImage)
    }
}

/// Every address with a way to copy it. The one seen from outside is asked only when the person wants it.
private struct AddressCard: View {
    @Environment(NetworkMonitor.self) private var network
    let now: NetworkSnapshot
    let tunnel: Tunnel?

    private func first(_ link: Connection?, _ ipv6: Bool) -> String? {
        let list = (ipv6 ? link?.ipv6 : link?.ipv4) ?? []
        return list.first { now.outgoing.contains($0) } ?? list.first { AddressScope($0) != .link }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Addresses").font(Face.text(14, .medium)).foregroundStyle(Ink.muted).padding(.bottom, 8)
            AddressRow(name: "Local", value: first(now.physical, false))
            AddressRow(name: "IPv6", value: first(now.physical, true))
            AddressRow(name: "Router", value: now.router)
            AddressRow(name: "DNS", value: now.dns.isEmpty ? nil : now.dns.prefix(2).joined(separator: ", "))
            if let tunnel { AddressRow(name: "VPN", value: first(tunnel.link, false) ?? first(tunnel.link, true)) }
            Spacer(minLength: 6)
            outside
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card()
    }

    @ViewBuilder private var outside: some View {
        switch network.outside {
        case .known(let value):
            AddressRow(name: "Public", value: value.address, note: value.country)
        case .asking:
            HStack(spacing: 10) {
                Text("Public").secondaryText(12)
                ProgressView().controlSize(.small)
            }.frame(height: 32)
        case .unknown, .failed:
            HStack(spacing: 4) {
                Text("Public").secondaryText(12).frame(width: 58, alignment: .leading)
                Button(network.outside == .failed ? "No answer. Try again" : "Show public address") {
                    Task { await network.askOutside() }
                }.buttonStyle(LinkStyle()).accessibilityIdentifier("public-address")
                InfoTip(
                    "Asks cloudflare.com, which sees your address like any site you open. Asked only when you click."
                )
            }.frame(height: 32)
        }
    }
}

private struct AddressRow: View {
    let name: String
    let value: String?
    var note: String?
    @State private var copied = false
    var body: some View {
        HStack(spacing: 4) {
            Text(name).secondaryText(12).frame(width: 58, alignment: .leading)
            Text(value ?? "None").font(Face.text(13, .bold)).monospacedDigit().lineLimit(1).truncationMode(.middle)
                .foregroundStyle(value == nil ? Ink.muted : Ink.text).textSelection(.enabled).help(value ?? "")
            if let note { Text(note).secondaryText(12).padding(.leading, 4) }
            Spacer(minLength: 4)
            if let value {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(value, forType: .string)
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(copied ? Ink.mint : Ink.muted).frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Copy").accessibilityLabel("Copy " + name)
            }
        }.frame(height: 32).accessibilityElement(children: .contain)
    }
}

private struct RadioCard: View {
    let radio: Radio
    var body: some View {
        HStack(spacing: 14) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(1..<5) { bar in
                    RoundedRectangle(cornerRadius: 2).fill(bar <= radio.bars ? Ink.mint : Ink.raised)
                        .frame(width: 6, height: 8 + CGFloat(bar) * 5)
                }
            }.frame(width: 46, height: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(radio.quality).font(Face.display(18))
                Text([radio.standard, radio.band, radio.channel.map { "channel \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .secondaryText(12)
                Text("\(radio.signal) dBm · \(Fmt.count(Int(radio.megabits))) Mbps").secondaryText(12).monospacedDigit()
            }.lineLimit(1)
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity).card().accessibilityElement(children: .combine)
            .help("Mbps is the speed of the radio link, not of your internet plan.")
    }
}

/// Three short lines of wind between two points.
private struct WindLink: View {
    let open: Bool
    @Environment(\.still) private var still
    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !open)) { clock in
                let time = clock.date.timeIntervalSinceReferenceDate
                VStack(spacing: 7) {
                    ForEach(0..<3, id: \.self) { index in
                        let phase = (time / 1.9 + Double(index) * 0.31).truncatingRemainder(dividingBy: 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Ink.track)
                            if open {
                                Capsule().fill(Ink.mint).frame(width: geo.size.width * 0.34)
                                    .offset(x: still ? geo.size.width * 0.33 : geo.size.width * (1.34 * phase - 0.34))
                            }
                        }.frame(height: 5).clipShape(Capsule())
                    }
                }.frame(maxHeight: .infinity)
            }
        }.frame(height: 68).padding(.bottom, 25).frame(minWidth: 18).accessibilityHidden(true)
    }
}
