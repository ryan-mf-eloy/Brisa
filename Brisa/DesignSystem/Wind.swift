import SwiftUI

/// The mark of Brisa drawn with data: a line comes from the left and curls around the circle. Only the curl carries the
/// value, from the bottom up to three quarters of a turn. The straight part leads the eye from the label to it.
struct WindLine: Shape {
    static let turn = 270.0
    var fraction: Double
    /// Distance from the outer line, so that several lines stay parallel.
    var inset: CGFloat = 0
    var width: CGFloat = 12
    /// Where the straight part starts.
    var lead: CGFloat = 0
    var curlOnly = false
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = max(1, (rect.height - width) / 2 - inset)
        let center = CGPoint(x: rect.maxX - rect.height / 2, y: rect.midY)
        let part = min(1, max(0, fraction))
        var path = Path()
        if !curlOnly {
            path.move(to: CGPoint(x: min(center.x, rect.minX + lead + width / 2), y: center.y + radius))
            path.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        }
        if part > 0 {
            path.addArc(
                center: center, radius: radius, startAngle: .degrees(90), endAngle: .degrees(90 - Self.turn * part),
                clockwise: true)
        }
        return path
    }
}

/// A stretch of the line that travels along it. Used while the total is unknown.
private struct Gust: Shape {
    let line: WindLine
    let phase: Double
    func path(in rect: CGRect) -> Path {
        let length = 0.4
        let head = phase * (1 + length)
        return line.path(in: rect).trimmedPath(from: max(0, head - length), to: min(1, head))
    }
}

struct WindTrack: Identifiable {
    let id: String
    /// From 0 to 1, or nil without a reading.
    let value: Double?
    let text: String
    let color: Color
    var action: (() -> Void)?
}

/// Up to three readings as parallel wind lines. Labels are real text and buttons, the drawing is only decoration.
struct WindGauge<Center: View>: View {
    let tracks: [WindTrack]
    var lead: CGFloat = 146
    @ViewBuilder let center: () -> Center
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = false
    @State private var hovered: String?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let width = size.height * 0.042
            let step = size.height * 0.094
            ZStack(alignment: .topLeading) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    line(track, inset: CGFloat(tracks.count - 1 - index) * step, width: width, size: size)
                }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    let inset = CGFloat(tracks.count - 1 - index) * step
                    row(track).frame(width: max(lead, size.width - size.height / 2), height: step)
                        .offset(y: size.height - width / 2 - inset - step / 2)
                }
                center().frame(width: size.height * 0.4, height: size.height * 0.4)
                    .offset(x: size.width - size.height * 0.7, y: size.height * 0.3)
            }
        }
        .onAppear {
            if still { shown = true } else { withAnimation(.smooth(duration: 0.9)) { shown = true } }
        }
    }

    private func line(_ track: WindTrack, inset: CGFloat, width: CGFloat, size: CGSize) -> some View {
        let fraction = shown ? track.value ?? 0 : 0
        let shape = WindLine(fraction: fraction, inset: inset, width: width, lead: lead)
        let full = WindLine(fraction: 1, inset: inset, width: width, lead: lead, curlOnly: true)
        let style = StrokeStyle(lineWidth: width, lineCap: .round)
        let color = track.value == nil ? Ink.track : track.color
        let start = UnitPoint(x: lead / max(1, size.width), y: 0.5)
        let end = UnitPoint(x: max(0, size.width - size.height) / max(1, size.width), y: 0.5)
        return ZStack {
            full.stroke(Ink.track, style: style)
            shape.stroke(
                LinearGradient(colors: [color.opacity(0), color], startPoint: start, endPoint: end), style: style)
        }
        .opacity(hovered == nil || hovered == track.id ? 1 : 0.28)
        .animation(still ? nil : .smooth(duration: 0.7), value: fraction)
        .animation(still ? nil : .easeOut(duration: 0.15), value: hovered)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func row(_ track: WindTrack) -> some View {
        let label = HStack(spacing: 9) {
            Circle().fill(track.value == nil ? Ink.muted.opacity(0.5) : track.color).frame(width: 8, height: 8)
            Text(track.id).secondaryText()
            Spacer(minLength: 4)
            Text(track.text).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
        }.lineLimit(1).frame(width: lead - 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        if let action = track.action {
            Button(action: action) { label }.buttonStyle(.plain)
                .onHover { hovered = $0 ? track.id : (hovered == track.id ? nil : hovered) }
                .accessibilityLabel(track.id + ", " + track.text)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }
}

extension WindGauge where Center == EmptyView {
    init(tracks: [WindTrack], lead: CGFloat = 146) {
        self.init(tracks: tracks, lead: lead, center: { EmptyView() })
    }
}

/// The gauge at rest, for screens that have nothing to measure yet. The symbol in the center says why.
struct WindRest: View {
    let symbol: String
    let tint: Color
    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let width = height * 0.075
            let tone = LinearGradient(
                colors: [Ink.track.opacity(0), Ink.track], startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5))
            ForEach(0..<3, id: \.self) { index in
                WindLine(
                    fraction: 1, inset: CGFloat(2 - index) * height * 0.13, width: width,
                    lead: CGFloat([1, 0, 2][index]) * height * 0.16
                ).stroke(tone, style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint)
                .frame(width: height, height: height).offset(x: geo.size.width - height)
        }.accessibilityHidden(true)
    }
}

/// The logo in motion. It fills as the work advances, or blows continuously while the total is unknown.
struct WindProgress: View {
    var fraction: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.height * 0.075
            let style = StrokeStyle(lineWidth: width, lineCap: .round)
            // Half the usual rate already looks fluid and leaves the processor to the work itself.
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still || fraction != nil)) { clock in
                let time = clock.date.timeIntervalSinceReferenceDate
                ZStack {
                    ForEach(0..<3, id: \.self) { index in
                        let line = WindLine(
                            fraction: 1, inset: CGFloat(2 - index) * geo.size.height * 0.15, width: width,
                            lead: CGFloat([1, 0, 2][index]) * geo.size.height * 0.16)
                        line.stroke(Ink.track, style: style)
                        if let fraction {
                            line.trim(from: 0, to: min(1, max(0, fraction))).stroke(Ink.pink, style: style)
                                .animation(still ? nil : .smooth(duration: 0.3), value: fraction)
                        } else if still {
                            line.trim(from: 0, to: 0.6).stroke(Ink.pink, style: style)
                        } else {
                            let phase = (time / 2.4 + Double(index) * 0.17).truncatingRemainder(dividingBy: 1)
                            Gust(line: line, phase: phase).stroke(Ink.pink, style: style)
                        }
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}
