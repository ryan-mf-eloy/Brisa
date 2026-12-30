import SwiftUI

/// Movement has a meaning here: what arrives comes with the wind, what was chosen answers the touch, and a number runs
/// to its value. Everything is short and stops when the person asks macOS to reduce motion.
enum Motion {
    static let touch = Animation.spring(duration: 0.3, bounce: 0.35)
    static let flow = Animation.smooth(duration: 0.38)
    static let reveal = Animation.smooth(duration: 0.9)
}

private struct StillKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True when the person asked macOS to reduce motion. Every animation of the app asks this first.
    var still: Bool {
        get { self[StillKey.self] }
        set { self[StillKey.self] = newValue }
    }
}

struct MotionSetting: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduced
    #if DEBUG
        // Test machines come with motion reduced. The interface tests ask for it back.
        private let forced = ProcessInfo.processInfo.environment["BRISA_TEST_MOTION"] != nil
    #else
        private let forced = false
    #endif
    func body(content: Content) -> some View { content.environment(\.still, reduced && !forced) }
}

private struct ArrivalKey: EnvironmentKey { static let defaultValue = 1.0 }

extension EnvironmentValues {
    /// 1 when a screen comes from below, and -1 from above. Its parts come from the same side.
    var arrival: Double {
        get { self[ArrivalKey.self] }
        set { self[ArrivalKey.self] = newValue }
    }
}

private struct Entrance: ViewModifier {
    let index: Int
    @Environment(\.still) private var still
    @Environment(\.arrival) private var arrival
    @State private var shown = false
    /// Rows far down a list are already there when the person scrolls to them.
    private var settled: Bool { shown || still || index > 12 }
    func body(content: Content) -> some View {
        content.opacity(settled ? 1 : 0).offset(y: settled ? 0 : 14 * arrival)
            .onAppear {
                guard !settled else { return }
                withAnimation(Motion.flow.delay(Double(index) * 0.035)) { shown = true }
            }
    }
}

extension View {
    /// Parts of a screen arrive one after the other, in reading order.
    func entrance(_ index: Int = 0) -> some View { modifier(Entrance(index: index)) }
    /// For text that changes its face or size and symbols that become others. Interpolating them needs Metal, which ends
    /// the app on a virtual Intel Mac. They change at once, and what is around them moves.
    func steady() -> some View { transaction { $0.animation = nil } }
}

/// A figure that runs to its new value. The unit does not change on the way, and VoiceOver hears only the result.
struct RollingFigure: View {
    let text: String
    var size: CGFloat = 28
    @Environment(\.still) private var still
    @State private var shown = 0.0
    init(_ text: String, size: CGFloat = 28) {
        self.text = text
        self.size = size
    }

    /// "1,234.5 MB" becomes 1234.5 with one decimal and " MB".
    struct Parts: Equatable {
        let number: Double
        let decimals: Int
        let unit: String
        init?(_ text: String) {
            let digits = text.prefix { $0.isNumber || $0 == "." || $0 == "," }
            guard let number = Double(digits.filter { $0 != "," }) else { return nil }
            self.number = number
            decimals = digits.firstIndex(of: ".").map { digits.distance(from: $0, to: digits.endIndex) - 1 } ?? 0
            unit = String(text.dropFirst(digits.count))
        }
        func text(at value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(decimals)).locale(Fmt.locale)) + unit
        }
    }

    var body: some View {
        let parts = Parts(text)
        Group {
            if let parts, !still {
                Runner(value: shown, parts: parts, final: text, size: size)
                    // One place for the first value and the next ones. With two, a value that changed while the view
                    // appeared could be replaced by the older one, and the figure would stay wrong.
                    .onChange(of: parts, initial: true) { old, new in
                        if old.unit != new.unit { shown = new.number * 0.6 }
                        withAnimation(old == new ? Motion.reveal : Motion.flow) { shown = new.number }
                    }
                    // Whatever happened on the way, the figure ends in the value it was given.
                    .task(id: parts) {
                        try? await Task.sleep(for: .seconds(1.2))
                        if !Task.isCancelled && shown != parts.number { shown = parts.number }
                    }
            } else {
                Figure(text, size: size)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel(text)
    }

    private struct Runner: View, Animatable {
        var value: Double
        let parts: Parts
        let final: String
        let size: CGFloat
        nonisolated var animatableData: Double {
            get { value }
            set { value = newValue }
        }
        var body: some View { Figure(value == parts.number ? final : parts.text(at: value), size: size) }
    }
}

/// The end of a job: a ring closes, the check is drawn and the ring opens once more, like air leaving.
struct DoneMark: View {
    var color = Ink.mint
    var symbol: String?
    @Environment(\.still) private var still
    @State private var ring = 0.0
    @State private var check = 0.0
    @State private var burst = 0.0
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.5 * (1 - burst)), lineWidth: 2).scaleEffect(1 + burst * 0.7)
            Circle().stroke(Ink.track, lineWidth: 4)
            Circle().trim(from: 0, to: ring).stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
            if let symbol {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(color)
                    .scaleEffect(0.4 + 0.6 * check).opacity(check)
            } else {
                CheckLine().trim(from: 0, to: check)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)).padding(15)
            }
        }
        .frame(width: 50, height: 50).accessibilityHidden(true)
        .onAppear {
            guard !still else {
                ring = 1
                check = 1
                burst = 1
                return
            }
            withAnimation(.smooth(duration: 0.55)) { ring = 1 }
            withAnimation(.spring(duration: 0.4, bounce: 0.2).delay(0.4)) { check = 1 }
            withAnimation(.easeOut(duration: 0.7).delay(0.5)) { burst = 1 }
        }
    }
}
