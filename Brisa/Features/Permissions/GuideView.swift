import AppKit
import BrisaCore
import SwiftUI

/// Beside System Settings: Brisa, ready to be dragged into the list.
struct GuideCard: View {
    @Environment(Guide.self) private var guide
    @Environment(\.still) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Face.display(16)).steady().accessibilityIdentifier("guide-title")
                    Text(detail).secondaryText(12).steady()
                }
                Spacer(minLength: 4)
                Button {
                    guide.end()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.muted)
                        .frame(width: 24, height: 24).background(Ink.track, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).help("Close this guide").accessibilityLabel("Close this guide")
                    .accessibilityIdentifier("guide-close")
            }
            switch guide.phase {
            case .showing, .dragging: tile
            case .dropped, .done: ending.transition(.opacity)
            }
        }
        .padding(16).frame(width: GuidePlace.card.width, height: GuidePlace.card.height, alignment: .top)
        .background(Ink.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Ink.raised))
        .animation(still ? nil : Motion.flow, value: guide.phase)
    }

    private var title: String {
        switch guide.phase {
        case .showing: "Drag Brisa into the list"
        case .dragging: "Drop it in the list"
        case .dropped: "Leave the switch on"
        case .done: guide.pane == .disk ? "Brisa sees the whole disk" : "Brisa can remove apps"
        }
    }
    private var detail: String {
        switch guide.phase {
        case .showing: "Already there? Turn it on."
        case .dragging: "Anywhere among the other apps."
        case .dropped: "macOS may ask for your password."
        case .done: "You can change it here at any time."
        }
    }

    private var tile: some View {
        HStack(spacing: 12) {
            AppFace(size: 38)
            Text("Brisa").font(Face.text(15, .bold))
            Spacer()
            HStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 3, height: 3) } }
                }
            }.foregroundStyle(Ink.muted).padding(.trailing, 4)
        }
        .padding(.horizontal, 12).frame(height: 56)
        .background(Ink.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Ink.pink.opacity(0.7), lineWidth: 1.5))
        .opacity(guide.phase == .dragging ? 0.35 : 1)
        .overlay(DragTile(guide: guide))
    }

    private var ending: some View {
        HStack(spacing: 12) {
            if guide.phase == .done {
                DoneMark().scaleEffect(0.8)
                Spacer()
                Button("Back to Brisa") { guide.leave() }.buttonStyle(ActionStyle(primary: true))
                    .accessibilityIdentifier("guide-back")
            } else {
                AppFace(size: 38)
                Button("Drag again") { guide.retry() }.buttonStyle(LinkStyle()).accessibilityIdentifier("guide-retry")
                Spacer()
                if guide.pane == .disk {
                    Button("Reopen Brisa") { guide.reopen() }.buttonStyle(ActionStyle(primary: true))
                        .help("Full access counts from the next time Brisa opens").accessibilityIdentifier("guide-reopen")
                } else {
                    Button("Back to Brisa") { guide.leave() }.buttonStyle(ActionStyle(primary: true))
                        .accessibilityIdentifier("guide-back")
                }
            }
        }.frame(height: 56)
    }
}

/// The icon of this very copy of the app, as the list of macOS shows it.
private struct AppFace: View {
    let size: CGFloat
    static let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    var body: some View {
        Image(nsImage: Self.image).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A real drag of the app, the same that the Finder makes. SwiftUI does not tell whether what was dragged was taken.
private struct DragTile: NSViewRepresentable {
    let guide: Guide
    func makeNSView(context: Context) -> Handle { Handle(guide: guide) }
    func updateNSView(_ view: Handle, context: Context) {}

    final class Handle: NSView, NSDraggingSource {
        private let guide: Guide
        private var start: NSPoint?
        init(guide: Guide) {
            self.guide = guide
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
            setAccessibilityLabel("Brisa. Drag it into the list of System Settings, or press the add button there and choose it.")
            setAccessibilityIdentifier("guide-app")
        }
        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        // The first click counts, although the window in front is the one of System Settings.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
        override func mouseUp(with event: NSEvent) {
            if start != nil { guide.again() }
            start = nil
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3 else { return }
            self.start = nil
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            let point = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: point.x - 28, y: point.y - 28, width: 56, height: 56), contents: AppFace.image)
            let session = beginDraggingSession(with: [item], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
            guide.began()
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // The list only takes note of the app. Nothing here can move it.
            context == .outsideApplication ? [.copy, .link, .generic] : []
        }
        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
            guide.ended(at: point, accepted: operation != [])
        }
    }
}

/// The drawing over the list: Brisa leaves the card, goes to the list, becomes one more row and its switch turns on. It
/// waits longer each time, and stops as soon as the person takes the app.
struct GuideLayer: View {
    @Environment(Guide.self) private var guide
    @Environment(\.still) private var still
    @State private var shown = false
    @State private var pressed = false
    @State private var travel = 0.0
    @State private var landed = false
    @State private var on = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let place = guide.place {
                let from = point(place.card, x: 47, y: 92, in: place)
                let to = point(place.row, x: 28, y: 22, in: place)
                if guide.phase == .showing {
                    // Cut at the edge of the card, so that the dots do not cross its words.
                    trail(from, to).frame(height: max(0, place.card.minY - place.layer.minY), alignment: .top).clipped()
                    row(place)
                    traveler.modifier(Flight(part: still ? 1 : travel, from: from, to: to))
                } else if guide.phase == .dragging {
                    target(place)
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: Moment(phase: guide.phase, replay: guide.replay, still: still)) { await play() }
    }

    private struct Moment: Equatable {
        let phase: Guide.Phase
        let replay: Int
        let still: Bool
    }

    private func point(_ frame: CGRect, x: CGFloat, y: CGFloat, in place: GuidePlace) -> CGPoint {
        CGPoint(x: frame.minX - place.layer.minX + x, y: frame.minY - place.layer.minY + y)
    }

    private func play() async {
        guard guide.phase == .showing else { return }
        guard !still else {
            (shown, travel, landed, on) = (true, 1, true, true)
            return
        }
        var pause = 1.0
        while !Task.isCancelled {
            (shown, pressed, travel, landed, on) = (false, false, 0, false, false)
            guard await wait(0.4) else { return }
            withAnimation(.smooth(duration: 0.3)) { shown = true }
            guard await wait(0.5) else { return }
            withAnimation(Motion.touch) { pressed = true }
            guard await wait(0.35) else { return }
            withAnimation(.smooth(duration: 1.15)) { travel = 1 }
            guard await wait(1.2) else { return }
            withAnimation(Motion.touch) { (pressed, landed) = (false, true) }
            guard await wait(0.55) else { return }
            withAnimation(Motion.touch) { on = true }
            guard await wait(1.5) else { return }
            withAnimation(.smooth(duration: 0.35)) { (shown, landed) = (false, false) }
            guard await wait(pause) else { return }
            // The list has to be free for the person too.
            pause = min(8, pause * 2)
        }
    }
    private func wait(_ seconds: Double) async -> Bool { (try? await Task.sleep(for: .seconds(seconds))) != nil }

    /// The app in the hand of the person: the real pointer of macOS over the real icon.
    private var traveler: some View {
        AppFace(size: 40)
            .scaleEffect(landed ? 0.6 : pressed ? 1.12 : 1)
            .overlay(alignment: .topLeading) {
                Image(nsImage: NSCursor.arrow.image).offset(x: 24, y: 24).opacity(landed || still ? 0 : 1)
            }
            .opacity(shown ? 1 : 0)
    }

    private func trail(_ from: CGPoint, _ to: CGPoint) -> some View {
        Trail(from: from, to: to).trim(from: 0, to: still ? 1 : travel)
            .stroke(Ink.pink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [1, 8])).opacity(shown ? 0.9 : 0)
    }

    /// What the list will show, drawn as an outline so that nobody takes it for the real one.
    private func row(_ place: GuidePlace) -> some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 26, height: 26)
            Text("Brisa").font(Face.text(13, .medium))
            Spacer()
            Capsule().fill(on ? Ink.pink : Ink.raised).frame(width: 36, height: 20)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(Ink.text).padding(2) }
        }
        .padding(.horizontal, 15).frame(width: place.row.width, height: place.row.height)
        .background(Ink.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(outline).opacity(landed ? 1 : 0)
        .offset(x: place.row.minX - place.layer.minX, y: place.row.minY - place.layer.minY)
    }

    private func target(_ place: GuidePlace) -> some View {
        Text("Drop here").font(Face.text(13, .bold)).foregroundStyle(Ink.text)
            .frame(width: place.row.width, height: place.row.height)
            .background(Ink.pink.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(outline)
            .offset(x: place.row.minX - place.layer.minX, y: place.row.minY - place.layer.minY)
    }

    private var outline: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Ink.pink, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
    }
}

/// The way from the card to the list, a curve like the one of the logo.
private struct Trail: Shape {
    let from: CGPoint
    let to: CGPoint
    static func bend(_ from: CGPoint, _ to: CGPoint) -> CGPoint { CGPoint(x: min(from.x, to.x) - 26, y: (from.y + to.y) / 2) }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: Self.bend(from, to))
        return path
    }
}

private struct Flight: ViewModifier, Animatable {
    var part: Double
    let from: CGPoint
    let to: CGPoint
    nonisolated var animatableData: Double {
        get { part }
        set { part = newValue }
    }
    func body(content: Content) -> some View {
        let bend = Trail.bend(from, to)
        let rest = 1 - part
        content.position(
            x: rest * rest * from.x + 2 * rest * part * bend.x + part * part * to.x,
            y: rest * rest * from.y + 2 * rest * part * bend.y + part * part * to.y)
    }
}
