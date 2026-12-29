import BrisaCore
import SwiftUI

/// How fast the internet is: one number while it runs, three when it ends, and what they are good for.
struct SpeedView: View {
    @Environment(SpeedTest.self) private var test
    @Environment(NetworkMonitor.self) private var network
    @Environment(\.still) private var still

    private var uploading: Bool { test.phase == .up }
    private var tint: Color { uploading ? Ink.violet : Ink.mint }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                if test.running {
                    live
                } else if let last = test.last {
                    result(last)
                } else {
                    start
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if test.history.count > 1 && !test.running { past.entrance(4) }
        }.padding(.top, 18)
    }

    private var tip: InfoTip {
        InfoTip(
            "Uses the test that comes with macOS, against servers of Apple, for about 40 seconds. A fast connection can move more than 1 GB, so avoid it on a metered network. Close downloads first for a fair number."
        )
    }

    // MARK: Before

    private var start: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            WindRest(symbol: "speedometer", tint: Ink.mint).frame(width: 250, height: 126).entrance()
            Text("How fast is it?").font(Face.display(34)).padding(.top, 26).entrance(1)
            Text("Download, upload and response").secondaryText(14).padding(.top, 4).entrance(1)
            HStack(spacing: 8) {
                run("Start")
                tip
            }.padding(.top, 26).entrance(2)
            failure.padding(.top, 16)
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity)
    }

    private func run(_ title: String) -> some View {
        Button(title) { test.start(network.snapshot?.physical?.id, tunnel: network.snapshot?.tunnels.isEmpty == false) }.buttonStyle(ActionStyle(primary: true))
            .accessibilityIdentifier("start-speed")
    }

    @ViewBuilder private var failure: some View {
        if let problem = test.problem {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.coral)
                Text(problem).secondaryText()
            }.accessibilityElement(children: .combine).accessibilityIdentifier("speed-problem")
        }
    }

    // MARK: While it runs

    private var live: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                step("Download", test.phase != .start, !uploading, Ink.mint)
                Capsule().fill(Ink.raised).frame(width: 36, height: 2)
                step("Upload", uploading, uploading, Ink.violet)
            }
            Figure(test.now > 0 ? Fmt.megabits(test.now) : "—", size: 84).steady()
                .accessibilityIdentifier("speed-now")
            plot.frame(maxWidth: 620).frame(height: 130)
            HStack(spacing: 8) {
                Button("Stop") { test.stop() }.buttonStyle(ActionStyle()).accessibilityIdentifier("stop-speed")
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity)
    }

    private func step(_ title: String, _ reached: Bool, _ active: Bool, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(reached ? color : Ink.raised).frame(width: 9, height: 9)
            Text(title).font(Face.text(14, active ? .bold : .medium)).foregroundStyle(active ? Ink.text : Ink.muted)
        }
    }

    private var plot: some View {
        let points = test.samples.enumerated().map { CGPoint(x: Double($0.offset), y: $0.element) }
        let top = CGFloat(max(1e6, test.samples.max() ?? 0)) * 1.1
        let end = CGFloat(max(40, points.count - 1))
        return ZStack {
            HistoryCurve(samples: points, top: top, filled: true, span: 0...end)
                .fill(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            HistoryCurve(samples: points, top: top, filled: false, span: 0...end)
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }

    // MARK: After

    private func result(_ last: SpeedResult) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 16) {
                panel("Download", "arrow.down", Fmt.megabits(last.down), Ink.mint).entrance()
                panel("Upload", "arrow.up", Fmt.megabits(last.up), Ink.violet).entrance(1)
                panel(
                    "Response", "timer", last.latency.map { "\(Int($0.rounded()))\u{00A0}ms" } ?? "—", Ink.sky
                ).entrance(2)
            }
            HStack(spacing: 10) {
                Text("Good for").secondaryText()
                ForEach(SpeedResult.Use.allCases, id: \.self) { use in
                    let good = last.suits(use)
                    HStack(spacing: 6) {
                        Image(systemName: good ? "checkmark" : "xmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(good ? Ink.mint : Ink.coral)
                        Text(use.rawValue).font(Face.text(12, .medium)).foregroundStyle(good ? Ink.text : Ink.muted)
                    }.padding(.horizontal, 11).frame(height: 28).background(Ink.track, in: Capsule())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(use.rawValue).accessibilityValue(good ? "yes" : "no")
                }
                if let busy = last.busy {
                    InfoTip(
                        "With the network busy it answers \(Fmt.count(Int(busy))) times a minute. Apple calls this responsiveness: under 200 calls may stutter during a download, over 1,000 is excellent."
                    )
                }
                Spacer(minLength: 0)
            }.entrance(3)
            failure
            HStack(spacing: 8) {
                run("Test again")
                tip
                Text(moment(last)).secondaryText(12).monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }

    private func moment(_ last: SpeedResult) -> String {
        let today = Calendar.current.isDateInToday(last.date)
        let day = today ? "Measured today at \(Fmt.time(last.date))" : "Measured on \(Fmt.date(last.date)) at \(Fmt.time(last.date))"
        return day + (last.tunnel == true ? ", with a VPN on" : "")
    }

    private func panel(_ title: String, _ symbol: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.background)
                    .frame(width: 30, height: 30).background(color, in: Circle())
                Text(title).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
            }
            RollingFigure(value, size: 46)
        }.padding(22).frame(maxWidth: .infinity, alignment: .leading).card()
            .accessibilityElement(children: .combine).accessibilityIdentifier("speed-" + title.lowercased())
    }

    private var past: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Before").font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(test.history.dropFirst()) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(Fmt.date(item.date)).secondaryText(11)
                            Fact("↓", Fmt.megabits(item.down))
                            Fact("↑", Fmt.megabits(item.up))
                        }.padding(12).card(14)
                    }
                }
            }.scrollIndicators(.never)
        }
    }
}
