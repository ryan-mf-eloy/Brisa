import AppKit
import BrisaCore
import Observation
import SwiftUI

/// Goes with the person into System Settings: a card with Brisa to drag, beside the window, and a drawing that shows where
/// it goes. macOS keeps the last word. Brisa only follows the frame of that window, which needs no permission, and reads
/// nothing in it.
@MainActor @Observable final class Guide {
    enum Phase { case showing, dragging, added, done }

    private(set) var pane = PrivacyPane.disk
    private(set) var phase = Phase.showing
    private(set) var place: GuidePlace?
    /// The panels wait for the window of System Settings to be in front, and the drawing waits for them.
    private(set) var visible = false
    /// A click on the app, without dragging it, shows the way again.
    private(set) var replay = 0

    /// False when the list may still have an entry of another build of Brisa.
    private(set) var clean = true

    private let permissions: Permissions
    /// Lists that already took the app, waiting for it to open again.
    @ObservationIgnored private var given = Set<PrivacyPane>()
    @ObservationIgnored private var card: NSPanel?
    @ObservationIgnored private var layer: NSPanel?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var settings = CGRect.zero
    /// When something of the person or of macOS last changed the list.
    @ObservationIgnored private var touched = ContinuousClock.now

    private static let app = "com.apple.systempreferences"
    /// Set when the app enters a list, so that Brisa opens again where the person was.
    static let returning = "permissionsReturning"

    init(permissions: Permissions) { self.permissions = permissions }

    /// macOS itself says that the app is in the list and turned on.
    var sure: Bool { permissions.state(of: pane)?.given == true }
    /// The list that Brisa entered before it closed to open again.
    static let last = "permissionsLast"

    /// Opens the list, and the card as soon as the window is there.
    func start(_ pane: PrivacyPane) {
        end()
        self.pane = pane
        phase = given.contains(pane) ? .added : .showing
        clean = true
        // "Quit & Reopen" of macOS has to work while the sheet with the permissions is open.
        for window in NSApp.windows where window.isSheet { window.preventsApplicationTerminationWhenModal = false }
        following = Task { [weak self] in
            await self?.clear()
            guard !Task.isCancelled else { return }
            pane.open()
            await self?.follow()
        }
    }

    /// The list keeps the signature of the app that entered it. After Brisa is built again, the old entry stays there with
    /// its switch on, does nothing, and does not take the new one. Brisa takes back only what is its own.
    private func clear() async {
        guard phase == .showing, let app = Bundle.main.bundleIdentifier, let name = pane.register else { return }
        switch permissions.state(of: pane) {
        case .on, .later: return
        // It may be right, and macOS did not tell.
        case nil, .added: clean = false
        // Not even an old entry that is turned on counts for this copy.
        case .off, .old, .ask: clean = await Command.run("/usr/bin/tccutil", ["reset", name, app]).status == 0
        }
    }

    func end() {
        following?.cancel()
        following = nil
        card?.orderOut(nil)
        layer?.orderOut(nil)
        card = nil
        layer = nil
        place = nil
        visible = false
    }

    // MARK: What the person does

    func began() { phase = .dragging }

    /// Told by macOS when the button of the mouse goes up. Only the window of System Settings counts.
    func ended(at point: NSPoint, accepted: Bool) {
        let inside = settings.contains(CGPoint(x: point.x, y: Self.height - point.y))
        guard accepted && inside else {
            phase = .showing
            return
        }
        add()
    }

    private func add() {
        phase = .added
        given.insert(pane)
        touched = .now
        UserDefaults.standard.set(true, forKey: Self.returning)
        UserDefaults.standard.set(pane.rawValue, forKey: Self.last)
        Soundboard.shared.play(.mark)
    }

    func again() { replay += 1 }

    /// The password was not given, or the app went somewhere else.
    func retry() {
        phase = .showing
        given.remove(pane)
        UserDefaults.standard.removeObject(forKey: Self.returning)
        UserDefaults.standard.removeObject(forKey: Self.last)
    }

    func leave() {
        end()
        NSApp.activate()
        if let window = AppDelegate.window, window.isVisible || window.isMiniaturized { window.makeKeyAndOrderFront(nil) }
    }

    /// macOS gives these permissions to the app from the next time it opens. A small script waits for this copy to end and
    /// opens Brisa again, so that there are never two of them.
    func reopen() {
        let script = "n=0; while kill -0 \"$1\" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done; exec /usr/bin/open \"$2\""
        let after = Process()
        after.executableURL = URL(fileURLWithPath: "/bin/sh")
        after.arguments = ["-c", script, "sh", String(getpid()), Bundle.main.bundlePath]
        guard (try? after.run()) != nil else { return }
        end()
        // An app with a sheet open refuses to quit.
        for window in NSApp.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        Engine.shared.guardian.leave()
        UserDefaults.standard.synchronize()
        // Whatever still holds the app does not keep the person waiting.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { _exit(0) }
        NSApp.terminate(nil)
    }

    // MARK: Following the window

    private static var height: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    private func follow() async {
        let start = ContinuousClock.now
        var seen = false
        var met = false
        var checked = start
        var moved = start
        while !Task.isCancelled {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.app).first
            let now = ContinuousClock.now
            // Closing the window ends System Settings.
            if running == nil && (seen || start.duration(to: now) > .seconds(20)) { return end() }
            let windows = running.map { Self.windows(of: $0.processIdentifier) } ?? []
            let frame = windows.first
            if let frame, let screen = Self.screen(with: frame) {
                seen = true
                settings = frame
                let new = GuidePlace(window: frame, screen: screen, line: pane == .disk ? 184 : 152)
                if new != place {
                    place = new
                    moved = now
                    arrange(new)
                }
            }
            let front = NSWorkspace.shared.frontmostApplication
            // A second window is a question of macOS, as the one for the password. Nothing may cover it.
            if windows.count != 1 { touched = now }
            let shown = windows.count == 1 && (front?.bundleIdentifier == Self.app || phase == .dragging)
            show(shown)
            met = met || shown
            // Back in Brisa with the job done.
            if met && front == .current && (phase == .added || phase == .done) { return end() }
            if phase != .done && checked.duration(to: now) > .seconds(1) {
                checked = now
                await permissions.refresh()
                settle(quiet: touched.duration(to: now) > .seconds(2.5))
            }
            // Close to the window while it moves, and light the rest of the time.
            let pause = !shown ? 300 : moved.duration(to: now) < .seconds(1) ? 16 : 100
            try? await Task.sleep(for: .milliseconds(pause))
        }
    }

    /// Follows what macOS says about the permission itself.
    private func settle(quiet: Bool) {
        let state = permissions.state(of: pane)
        switch (pane, phase) {
        case (_, .dragging), (_, .done): break
        // The disk can be read now, without opening the app again.
        case (.disk, _) where state == .on: finish()
        // The switch was turned on by hand.
        case (_, .showing): if state?.given == true { add() }
        // The password was not given.
        case (_, .added): if quiet, let state, !state.given, state != .added { retry() }
        }
    }

    private func finish() {
        phase = .done
        UserDefaults.standard.removeObject(forKey: Self.returning)
        Soundboard.shared.play(.scanDone)
    }

    /// The windows of the app, from the largest. Their frames are public. Titles and contents are not, and are not asked
    /// for.
    private static func windows(of process: pid_t) -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap { item -> CGRect? in
            guard item[kCGWindowOwnerPID as String] as? pid_t == process, item[kCGWindowLayer as String] as? Int == 0,
                let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 150, frame.height > 100
            else { return nil }
            return frame
        }.sorted { $0.width * $0.height > $1.width * $1.height }
    }

    /// The free part of the screen that holds most of the window, from the top left.
    private static func screen(with window: CGRect) -> CGRect? {
        func part(_ screen: NSScreen) -> CGFloat {
            let common = flip(screen.frame).intersection(window)
            return common.isNull ? 0 : common.width * common.height
        }
        return NSScreen.screens.max { part($0) < part($1) }.map { flip($0.visibleFrame) }
    }

    /// The list of windows counts from the top of the first screen, and AppKit from its bottom.
    private static func flip(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    }

    // MARK: The two panels

    private func arrange(_ place: GuidePlace) {
        if card == nil {
            card = panel("Brisa guide", GuideCard())
            layer = panel("Brisa guide drawing", GuideLayer())
            // Clicks and the dragged app go through the drawing to the list.
            layer?.ignoresMouseEvents = true
            layer?.setAccessibilityElement(false)
        }
        card?.setFrame(Self.flip(place.card), display: true)
        layer?.setFrame(Self.flip(place.layer), display: true)
    }

    private func show(_ shown: Bool) {
        guard let card, let layer, card.isVisible != shown else { return }
        if shown {
            card.orderFrontRegardless()
            layer.orderFrontRegardless()
        } else {
            layer.orderOut(nil)
            card.orderOut(nil)
        }
        visible = shown
    }

    private func panel(_ title: String, _ content: some View) -> NSPanel {
        let panel = GuidePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = title
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSHostingView(
            rootView: content.environment(self).environment(\.locale, Fmt.locale).font(Face.text())
                .foregroundStyle(Ink.text).modifier(MotionSetting()).preferredColorScheme(.dark))
        // The frame comes from the window of System Settings, never from the content.
        view.sizingOptions = []
        panel.contentView = view
        return panel
    }
}

/// Without a title bar a panel refuses the keyboard, and its buttons would not answer to it.
private final class GuidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
