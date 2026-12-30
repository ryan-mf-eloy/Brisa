import SwiftUI

/// Title and controls of a screen, always in the same place.
struct PageHeader<Actions: View>: View {
    let title: String
    @ViewBuilder let actions: () -> Actions
    var body: some View {
        HStack(spacing: 10) {
            Text(title).pageTitle().lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
            Spacer(minLength: 12)
            actions()
        }.frame(height: 40)
    }
}

/// Appears only on the screens where it filters something. ⌘F brings the focus here.
struct SearchField: View {
    let placeholder: String
    /// Darker than the panel where it is, when it is inside one.
    var fill = Ink.panel
    /// Where the search is the main thing, the field takes the place that is free.
    var limit: CGFloat = 220
    /// The field was entered, by a click or by the keyboard.
    var enter: () -> Void = {}
    /// Down or return goes on to the results.
    var next: (() -> Void)?
    /// Escape.
    var leave: (() -> Void)?
    @Environment(Router.self) private var router
    @FocusState private var searching: Bool
    var body: some View {
        @Bindable var router = router
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            TextField("", text: $router.search, prompt: Text(verbatim: "")).textFieldStyle(.plain)
                .font(Face.text(13)).focused($searching).accessibilityLabel(placeholder)
                .accessibilityIdentifier("search-field")
                .onSubmit { next?() }.onExitCommand(perform: leave)
                .onKeyPress(.downArrow) {
                    guard let next else { return .ignored }
                    next()
                    return .handled
                }
                .background(alignment: .leading) {
                    // The system draws its own placeholder too dark for this background.
                    if router.search.isEmpty {
                        Text(placeholder).secondaryText().lineLimit(1).accessibilityHidden(true)
                    }
                }
            if !router.search.isEmpty {
                Button {
                    router.search = ""
                    searching = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            } else if limit > 220 && !searching {
                Text("⌘F").font(Face.text(12, .medium)).foregroundStyle(Ink.muted.opacity(0.7)).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 13).frame(minWidth: 130, maxWidth: limit).frame(height: 34)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(searching ? Ink.pink : Color.clear, lineWidth: 1.5))
        .onAppear { take() }
        .onChange(of: router.finding) { _, _ in take() }
        .onChange(of: searching) { _, inside in if inside { enter() } }
    }
    private func take() {
        guard router.finding else { return }
        router.finding = false
        searching = true
    }
}

/// A choice between two or three views of the same content.
struct Segmented<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space
    @Environment(\.still) private var still
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let active = option.value == selection
                Button {
                    withAnimation(still ? nil : .snappy(duration: 0.22)) { selection = option.value }
                } label: {
                    Text(option.title).font(Face.text(12, .bold))
                        .foregroundStyle(active ? Ink.text : Ink.muted)
                        .padding(.horizontal, 13).frame(height: 28)
                        .background {
                            if active { Capsule().fill(Ink.raised).matchedGeometryEffect(id: "active", in: space) }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3).background(Ink.panel, in: Capsule()).fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

/// A menu that looks like the other buttons and shows the current choice.
struct PillMenu<Content: View>: View {
    let label: String
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(ActionStyle()).fixedSize()
        .accessibilityLabel(label).accessibilityValue(title)
    }
}

/// Explanations stay one click away, so that the screen shows only what changes.
struct InfoTip: View {
    let text: String
    @State private var open = false
    init(_ text: String) { self.text = text }
    var body: some View {
        Button {
            open.toggle()
        } label: {
            Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(Ink.muted)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(text).accessibilityLabel("About these numbers").accessibilityHint(text)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(text).secondaryText().lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(width: 270, alignment: .leading).padding(16).background(Ink.panel)
        }
    }
}

/// One reading in a line of readings. The color stays in the dot, the text keeps its contrast.
struct Fact: View {
    let title: String
    let value: String
    var tint: Color?
    init(_ title: String, _ value: String, tint: Color? = nil) {
        self.title = title
        self.value = value
        self.tint = tint
    }
    var body: some View {
        HStack(spacing: 6) {
            if let tint { Circle().fill(tint).frame(width: 8, height: 8) }
            Text(title).secondaryText()
            Text(value).font(Face.text(13, .bold)).monospacedDigit()
        }.lineLimit(1).fixedSize().accessibilityElement(children: .combine)
    }
}

/// Checkbox of the app for settings, in place of the blue one of the system.
struct MarkToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                MarkBox(value: configuration.isOn ? .on : .off)
                configuration.label
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "on" : "off")
            .accessibilityAddTraits(.isToggle)
    }
}

/// Background of a list row: a quiet highlight, and optionally its share as a line under the text.
struct RowSurface: ViewModifier {
    var active = false
    var share: Double?
    var color = Ink.raised
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.padding(.bottom, share == nil ? 0 : 6).background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? Ink.raised.opacity(0.75) : Ink.text.opacity(hovering ? 0.045 : 0))
        }.overlay(alignment: .bottom) {
            if let share {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Ink.track)
                        if share > 0 { Capsule().fill(color).frame(width: max(3, geo.size.width * min(1, share))) }
                    }
                }.frame(height: 3).padding(.horizontal, 12).padding(.bottom, 4)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.onHover { hovering = $0 }
    }
}

extension View {
    func rowSurface(active: Bool = false, share: Double? = nil, color: Color = Ink.raised) -> some View {
        modifier(RowSurface(active: active, share: share, color: color))
    }
}

/// A short fact that needs no sentence: a symbol and two or three words.
struct Chip: View {
    let symbol: String
    let text: String
    var tint = Ink.muted
    init(_ text: String, symbol: String, tint: Color = Ink.muted) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(Face.text(12, .medium)).foregroundStyle(Ink.muted)
        }
        .lineLimit(1).fixedSize().padding(.horizontal, 11).frame(height: 28).background(Ink.track, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// How much, in a few blocks. Used for risk and heat, always with a word beside it.
struct Meter: View {
    let level: Int
    let of: Int
    let color: Color
    @Environment(\.still) private var still
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<of, id: \.self) { index in
                Capsule().fill(index < level ? color : Ink.raised).frame(height: 6)
                    .animation(still ? nil : Motion.flow.delay(Double(index) * 0.06), value: level)
            }
        }.accessibilityHidden(true)
    }
}

/// A scale made of dots. The filled ones are the value now, and the faint ones go up to the highest value seen.
struct DotScale: View {
    /// From 0 to 1.
    let value: Double
    var peak: Double?
    var count = 22
    let color: Color
    @Environment(\.still) private var still
    var body: some View {
        ZStack {
            Dots(filled: Double(count), count: count).fill(Ink.raised.opacity(0.75))
            if let peak { Dots(filled: dots(peak), count: count).fill(color.opacity(0.36)) }
            Dots(filled: dots(value), count: count).fill(color)
        }
        .frame(height: 8).animation(still ? nil : Motion.flow, value: value).accessibilityHidden(true)
    }
    private func dots(_ part: Double) -> Double { (min(1, max(0, part)) * Double(count)).rounded() }
}

/// One shape for the whole line keeps a screen with dozens of sensors light. The last dot grows into place.
struct Dots: Shape {
    var filled: Double
    let count: Int
    var animatableData: Double {
        get { filled }
        set { filled = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard count > 1, rect.width > 0 else { return path }
        let side = min(rect.height, rect.width / CGFloat(count) * 0.64)
        let step = (rect.width - side) / CGFloat(count - 1)
        for index in 0..<count {
            let size = side * CGFloat(min(1, max(0, filled - Double(index))))
            guard size > 0 else { break }
            let center = rect.minX + side / 2 + step * CGFloat(index)
            path.addEllipse(in: CGRect(x: center - size / 2, y: rect.midY - size / 2, width: size, height: size))
        }
        return path
    }
}

/// A choice big enough to explain itself: a symbol, a name and a few words.
struct ChoiceCard: View {
    let symbol, title, text: String
    let active: Bool
    let choose: () -> Void
    @State private var hovering = false
    @Environment(\.still) private var still
    var body: some View {
        Button(action: choose) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                    .foregroundStyle(active ? Ink.background : Ink.muted)
                    .frame(width: 46, height: 46)
                    .background(active ? Ink.pink : Ink.track, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(Face.display(17))
                    Text(text).secondaryText(12)
                }.lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(14).background(Ink.text.opacity(hovering && !active ? 0.03 : 0)).card()
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Ink.pink, lineWidth: 2).opacity(active ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .animation(still ? nil : Motion.touch, value: active)
        .accessibilityLabel(title + ", " + text).accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// What happens next, as a path with the current step lit.
struct Steps: View {
    struct Step {
        let symbol, text: String
        init(_ symbol: String, _ text: String) {
            self.symbol = symbol
            self.text = text
        }
    }
    let steps: [Step]
    var current = 0
    var body: some View {
        HStack(spacing: 10) {
            ForEach(steps.indices, id: \.self) { index in
                if index > 0 { Capsule().fill(Ink.raised).frame(height: 2).frame(maxWidth: 44) }
                HStack(spacing: 8) {
                    Image(systemName: steps[index].symbol).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(index == current ? Ink.background : Ink.muted).frame(width: 28, height: 28)
                        .background(index == current ? Ink.pink : Ink.track, in: Circle())
                    Text(steps[index].text).font(Face.text(12, index == current ? .bold : .regular))
                        .foregroundStyle(index == current ? Ink.text : Ink.muted)
                }.lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}
