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

    /// Where something carried by the line is, from 0 at the start to 1 at the end of the whole turn.
    func point(at position: Double, in size: CGSize) -> CGPoint {
        let radius = max(1, (size.height - width) / 2 - inset)
        let center = CGPoint(x: size.width - size.height / 2, y: size.height / 2)
        let start = min(center.x, lead + width / 2)
        let straight = center.x - start
        let turn = radius * CGFloat(Self.turn) * .pi / 180
        let distance = CGFloat(min(1, max(0, position))) * (straight + turn)
        guard distance > straight else { return CGPoint(x: start + distance, y: center.y + radius) }
        let angle = .pi / 2 - (distance - straight) / radius
        return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }
}

/// A stretch of the line that travels along it. Used while the total is unknown, and once after each new reading asked
/// by the person.
private struct Gust: Shape {
    let line: WindLine
    var phase: Double
    var length = 0.4
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }
    func path(in rect: CGRect) -> Path {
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
    /// A gust runs along the lines each time this number changes.
    var pulse = 0
    @ViewBuilder let center: () -> Center
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = false
    @State private var gust = 1.0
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
        .onChange(of: pulse) { _, _ in
            guard !still else { return }
            gust = 0
            withAnimation(.easeInOut(duration: 1.1)) { gust = 1 }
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
            Gust(line: shape, phase: gust, length: 0.22).stroke(Ink.text.opacity(gust < 1 ? 0.5 : 0), style: style)
        }
        .opacity(hovered == nil || hovered == track.id ? 1 : 0.28)
        .animation(still ? nil : .smooth(duration: 0.7), value: fraction)
        .animation(still ? nil : .easeOut(duration: 0.15), value: hovered)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func row(_ track: WindTrack) -> some View {
        let label = HStack(spacing: 9) {
            Circle().fill(track.value == nil ? Ink.muted.opacity(0.5) : track.color).frame(width: 8, height: 8)
            Text(track.id).font(Face.text(14, .medium)).foregroundStyle(Ink.muted)
            Spacer(minLength: 4)
            Text(track.text).font(Face.display(17)).monospacedDigit()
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

/// The logo in motion. It fills as the work advances, or blows continuously while the total is unknown. Small leaves
/// travel on the lines: they are drawn to the center, where the symbol says what happens to them.
struct WindProgress: View {
    var fraction: Double?
    var symbol = "magnifyingglass"
    @Environment(\.accessibilityReduceMotion) private var still
    private static let leaves = 11

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let width = size.height * 0.075
            let style = StrokeStyle(lineWidth: width, lineCap: .round)
            // Half the usual rate already looks fluid and leaves the processor to the work itself.
            TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { clock in
                let time = clock.date.timeIntervalSinceReferenceDate
                ZStack(alignment: .topLeading) {
                    ForEach(0..<3, id: \.self) { index in
                        let line = line(index, size, width)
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
                    if !still { ForEach(0..<Self.leaves, id: \.self) { leaf($0, time, size, width) } }
                    Image(systemName: symbol).font(.system(size: size.height * 0.11, weight: .semibold))
                        .foregroundStyle(Ink.text)
                        .scaleEffect(still ? 1 : 1 + 0.07 * sin(time * 4.2))
                        .frame(width: size.height, height: size.height).offset(x: size.width - size.height)
                }
            }
        }.accessibilityHidden(true)
    }

    private func line(_ index: Int, _ size: CGSize, _ width: CGFloat) -> WindLine {
        WindLine(
            fraction: 1, inset: CGFloat(2 - index) * size.height * 0.15, width: width,
            lead: CGFloat([1, 0, 2][index]) * size.height * 0.16)
    }

    private func leaf(_ number: Int, _ time: Double, _ size: CGSize, _ width: CGFloat) -> some View {
        let seed = Double(number) * 0.618
        let speed = 3.0 + (seed * 7).truncatingRemainder(dividingBy: 1.4)
        let phase = (time / speed + seed).truncatingRemainder(dividingBy: 1)
        // Slow at first, then taken by the turn.
        let position = phase * phase * (3 - 2 * phase)
        let point = line(number % 3, size, width).point(at: position, in: size)
        let fade = min(1, phase * 6) * min(1, (1 - phase) * 5)
        let side = width * 0.42
        return RoundedRectangle(cornerRadius: side * 0.3).fill(Ink.text).frame(width: side, height: side)
            .rotationEffect(.degrees(phase * 420 + seed * 90)).opacity(fade * 0.95)
            .offset(x: point.x - side / 2, y: point.y - side / 2)
    }
}
