import BrisaCore
import SwiftUI

struct NetworkView: View {
    @State private var network = NetworkMonitor()
    @State private var timeout = false
    @State private var attempt = 0
    @Environment(Monitor.self) private var monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Network") {
                Button("Network Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(ActionStyle())
            }
            if let route = network.route {
                RouteStatus(route: route)
            } else if timeout {
                EmptyPane(
                    symbol: "network", title: "No answer from macOS", text: "It has not reported a route yet.",
                    tint: Ink.gold
                ) {
                    Button("Try again") {
                        network.stop()
                        network.start()
                        attempt += 1
                    }.buttonStyle(ActionStyle(primary: true))
                }
            } else {
                ProgressView("Looking for the route…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 32).padding(.bottom, 28)
            .onAppear { if monitor.visible { network.start() } }
            .onChange(of: monitor.visible) { _, active in if active { network.start() } else { network.stop() } }
            .task(id: monitor.visible ? attempt : -1) {
                timeout = false
                guard monitor.visible else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled && network.route == nil { timeout = true }
            }
            .onDisappear { network.stop() }
    }
}

/// The way from this Mac to the network, drawn as a way. The wind runs along it only while there is a route.
private struct RouteStatus: View {
    let route: Route
    private var open: Bool { route.state == .available }
    private var title: String {
        switch route.state {
        case .available: "Connected"
        case .offline: "Offline"
        case .requiresConnection: "Sign-in needed"
        case .unknown: "Unknown"
        }
    }

    var body: some View {
        let tips = route.state.guidance(expensive: route.costly, constrained: route.restricted, dns: route.dns)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Face.display(52)).foregroundStyle(open ? Ink.text : Ink.gold)
                HStack(spacing: 2) {
                    Text(route.interface + " · " + Fmt.time(route.time)).secondaryText(15).monospacedDigit()
                    InfoTip(
                        "Brisa only reads what macOS reports and sends nothing. A route does not prove that the internet answers, or how fast it is."
                    )
                }
            }.padding(.top, 14).entrance()
            Spacer(minLength: 16)
            HStack(spacing: 0) {
                node("laptopcomputer", "This Mac", true)
                WindLink(open: open)
                node(route.symbol, route.interface, open)
                WindLink(open: open)
                node("globe", "Network", open)
            }.frame(maxWidth: 820).frame(maxWidth: .infinity).entrance(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("This Mac, \(route.interface), \(open ? "route available" : "no route")")
            Spacer(minLength: 16)
            if !tips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(tips, id: \.self) { Note($0, symbol: "lightbulb", tint: Ink.gold) }
                }.padding(.bottom, 18).entrance(2)
            }
            HStack(spacing: 14) {
                trait("IPv4", open && route.ipv4, "Yes", "No").entrance(2)
                trait("IPv6", open && route.ipv6, "Yes", "No").entrance(3)
                trait("DNS", open && route.dns, "Yes", "No").entrance(4)
                trait("Metered", route.costly, "Yes", "No", good: false).entrance(5)
                trait("Low Data Mode", route.restricted, "On", "Off", good: false).entrance(6)
            }
        }
    }

    private func node(_ symbol: String, _ text: String, _ lit: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 30, weight: .regular))
                .foregroundStyle(lit ? Ink.background : Ink.muted).frame(width: 88, height: 88)
                .background(lit ? Ink.mint : Ink.track, in: Circle())
            Text(text).font(Face.text(14, .bold)).foregroundStyle(lit ? Ink.text : Ink.muted).lineLimit(1)
        }.frame(width: 120)
    }

    /// `good` says whether the light color fits a "yes". A metered network is a warning, not a feature.
    private func trait(_ name: String, _ on: Bool, _ yes: String, _ no: String, good: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).secondaryText(13).lineLimit(1)
                Spacer(minLength: 0)
                Circle().fill(on ? (good ? Ink.mint : Ink.gold) : Ink.raised).frame(width: 9, height: 9)
            }
            Text(on ? yes : no).font(Face.display(22)).foregroundStyle(on ? Ink.text : Ink.muted)
        }.padding(16).frame(maxWidth: .infinity).card().accessibilityElement(children: .combine)
    }
}

/// Three short lines of wind between two points.
private struct WindLink: View {
    let open: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || !open)) { clock in
                let time = clock.date.timeIntervalSinceReferenceDate
                VStack(spacing: 9) {
                    ForEach(0..<3, id: \.self) { index in
                        let phase = (time / 1.9 + Double(index) * 0.31).truncatingRemainder(dividingBy: 1)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Ink.track)
                            if open {
                                Capsule().fill(Ink.mint).frame(width: geo.size.width * 0.34)
                                    .offset(x: still ? geo.size.width * 0.33 : geo.size.width * (1.34 * phase - 0.34))
                            }
                        }.frame(height: 6).clipShape(Capsule())
                    }
                }.frame(maxHeight: .infinity)
            }
        }.frame(height: 88).padding(.bottom, 29).padding(.horizontal, 4).accessibilityHidden(true)
    }
}
