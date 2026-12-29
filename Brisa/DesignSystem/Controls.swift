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
    @Environment(Router.self) private var router
    @FocusState private var searching: Bool
    var body: some View {
        @Bindable var router = router
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            TextField("", text: $router.search, prompt: Text(verbatim: "")).textFieldStyle(.plain)
                .font(.system(size: 13)).focused($searching).accessibilityLabel(placeholder)
                .background(alignment: .leading) {
                    // The system draws its own placeholder too dark for this background.
                    if router.search.isEmpty {
                        Text(placeholder).secondaryText().lineLimit(1).accessibilityHidden(true)
                    }
                }
            if !router.search.isEmpty {
                Button {
                    router.search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                }.buttonStyle(.plain).accessibilityLabel("Limpar busca")
            }
        }
        .padding(.horizontal, 13).frame(minWidth: 130, maxWidth: 220).frame(height: 34)
        .background(Ink.panel, in: Capsule())
        .overlay(Capsule().strokeBorder(searching ? Ink.pink : Color.clear, lineWidth: 1.5))
        .onAppear { take() }
        .onChange(of: router.finding) { _, _ in take() }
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
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let active = option.value == selection
                Button {
                    withAnimation(still ? nil : .snappy(duration: 0.22)) { selection = option.value }
                } label: {
                    Text(option.title).font(.system(size: 12, weight: .semibold))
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
        .buttonStyle(.plain).help(text).accessibilityLabel("Entenda estes números").accessibilityHint(text)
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
            Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit()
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
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "marcado" : "desmarcado")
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
    /// A short entrance when the screen changes.
    func entrance() -> some View { modifier(Entrance()) }
}

private struct Entrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(shown || still ? 1 : 0).offset(y: shown || still ? 0 : 8)
            .onAppear { withAnimation(still ? nil : .smooth(duration: 0.28)) { shown = true } }
    }
}
