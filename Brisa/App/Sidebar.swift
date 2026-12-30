import BrisaCore
import SwiftUI

/// The way around the app. Every tab is on screen at any size of the window: they share its height, and nothing scrolls.
struct Sidebar: View {
    static let width: CGFloat = 112
    @Environment(Router.self) private var router
    @Environment(LibraryModel.self) private var library
    @Environment(Guardian.self) private var guardian
    @Environment(\.still) private var still
    @State private var settings = false
    @State private var pointed: Destination?
    /// The last tab under the pointer. The light goes out where it was.
    @State private var spot = Destination.overview
    /// It slides only from another tab, and lights up in place when it comes from outside.
    @State private var slides = false

    var body: some View {
        VStack(spacing: 0) {
            Image("Breeze").resizable().interpolation(.high).scaledToFit().frame(width: 44, height: 44)
                .frame(height: 66).padding(.bottom, 4).accessibilityLabel("Brisa")
            GeometryReader { area in tabs(TabSize(area.size.height / CGFloat(Destination.allCases.count))) }
            activity.padding(.top, 8)
            HStack(spacing: 2) {
                AlertBell()
                gear
            }.padding(.top, 6).padding(.bottom, 14)
        }
    }

    private func tabs(_ size: TabSize) -> some View {
        ZStack(alignment: .top) {
            shape(size, Ink.text.opacity(0.045)).opacity(pointed == nil || pointed == router.current ? 0 : 1)
                .animation(still ? nil : Motion.touch, value: pointed == nil)
                .offset(y: CGFloat(spot.place) * size.step).animation(still || !slides ? nil : Motion.touch, value: spot)
            // The same shape, each time a little later: together they stretch on the way and are one when they arrive.
            ForEach(0..<4, id: \.self) { late in
                shape(size, Ink.track).offset(y: CGFloat(router.current.place) * size.step)
                    .animation(still ? nil : .spring(duration: 0.3 + 0.05 * Double(late), bounce: 0.2), value: router.current)
            }
            VStack(spacing: 0) {
                ForEach(Destination.allCases) { screen in
                    NavTab(screen: screen, size: size, active: router.current == screen, pointed: pointed == screen) { router.go(screen) }
                        .onHover { inside in
                            if inside {
                                slides = pointed != nil
                                spot = screen
                                pointed = screen
                            } else if pointed == screen {
                                pointed = nil
                            }
                        }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .top)
    }

    private func shape(_ size: TabSize, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(color).frame(width: 96, height: size.step - size.gap)
    }

    private var gear: some View {
        Button {
            settings.toggle()
        } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 15)).foregroundStyle(Ink.muted.opacity(0.8))
                .frame(width: 44, height: 34).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Settings").accessibilityLabel("Settings").accessibilityIdentifier("settings")
            .popover(isPresented: $settings, arrowEdge: .trailing) {
                Preferences().padding(20).frame(width: 300).foregroundStyle(Ink.text).background(Ink.panel)
            }
    }

    /// Long work stays visible, and one click away, on every screen.
    @ViewBuilder private var activity: some View {
        if library.busy && ![.storage, .cleanup].contains(router.current) {
            working("Scanning", Fmt.count(library.status.visited), .storage, "Show the scan in progress")
        } else if library.cleaning && router.current != .cleanup {
            working("Cleaning", "\(library.moveDone) of \(library.moveTotal)", .cleanup, "Show the cleanup in progress")
        } else if guardian.busy && router.current != .security {
            working("Checking", Fmt.count(guardian.count.seen), .security, "Show the malware scan in progress")
        }
    }
    private func working(_ title: String, _ detail: String, _ screen: Destination, _ spoken: String) -> some View {
        Button {
            router.go(screen)
        } label: {
            VStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text(title).font(Face.text(11, .bold))
                Text(detail).secondaryText(11).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }.frame(width: 100).contentShape(Rectangle())
        }.buttonStyle(.plain).help(spoken).accessibilityLabel(spoken).transition(.opacity)
    }
}

/// How large a tab is, from the height that each one has. Between the smallest window and a tall one everything in it
/// grows together, and beyond that the space stays free below.
struct TabSize: Equatable {
    static let range: ClosedRange<CGFloat> = 46...76
    let step: CGFloat
    init(_ room: CGFloat) { step = min(max(room, Self.range.lowerBound), Self.range.upperBound).rounded(.down) }
    private var part: CGFloat { (step - Self.range.lowerBound) / (Self.range.upperBound - Self.range.lowerBound) }
    private func between(_ small: CGFloat, _ large: CGFloat) -> CGFloat { ((small + (large - small) * part) * 2).rounded() / 2 }
    var icon: CGFloat { between(16, 22) }
    var text: CGFloat { between(11, 13) }
    /// Between the symbol and the name.
    var inside: CGFloat { between(2, 5) }
    /// Between two tabs.
    var gap: CGFloat { between(2, 8) }
}

/// A symbol with its name. The whole tab answers to the pointer. Only what is behind it moves: the size of both follows the
/// window, and a size that changes inside an animation needs Metal, also when the pointer is already here as Brisa opens.
private struct NavTab: View {
    let screen: Destination
    let size: TabSize
    let active, pointed: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: size.inside) {
                Image(systemName: screen.symbol).font(.system(size: size.icon, weight: .medium))
                    .foregroundStyle(active ? Ink.pink : pointed ? Ink.text : Ink.muted)
                    .frame(height: size.icon + 4)
                Text(screen.rawValue).font(Face.text(size.text, active ? .bold : .medium)).lineLimit(1).fixedSize()
                    .foregroundStyle(active || pointed ? Ink.text : Ink.muted)
            }.frame(width: 96, height: size.step - size.gap).contentShape(Rectangle()).steady()
        }
        .buttonStyle(TabPress()).frame(height: size.step, alignment: .top)
        .help("\(screen.rawValue) (⌘\(screen.place + 1))").accessibilityLabel(screen.rawValue)
        .accessibilityIdentifier("nav-" + screen.symbol)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The tab gives a little under the finger.
private struct TabPress: ButtonStyle {
    @Environment(\.still) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !still ? 0.94 : 1)
            .animation(still ? nil : Motion.touch, value: configuration.isPressed)
    }
}
