import AppKit
import BrisaCore
import CoreServices
import Observation
import ServiceManagement
import SwiftUI

/// What the person decided about the app itself, with the same keys everywhere.
enum Preference {
    static let menuBar = "menuBar"
    static let menuValue = "menuValue"
    static let fahrenheit = "fahrenheit"
    /// The app stays in the menu bar after the window closes, unless the person turned it off.
    static var staysInMenuBar: Bool { UserDefaults.standard.object(forKey: menuBar) as? Bool ?? true }
    static var showsNumber: Bool {
        let value = UserDefaults.standard.string(forKey: menuValue).flatMap(MenuValue.init(rawValue:)) ?? .icon
        return staysInMenuBar && value != .icon
    }
}

/// A number beside the symbol in the menu bar.
enum MenuValue: String, CaseIterable, Identifiable {
    case icon = "Icon only"
    case cpu = "CPU"
    case memory = "Memory"
    case temperature = "Temperature"
    var id: Self { self }
}

/// The parts of the app that go on living when the window closes. Readings are collected at full pace while something
/// shows them, slowly while only a number in the menu bar does, and not at all otherwise. The alerts have a light pace of
/// their own, in `AlertWatch`, which goes on with the window closed and stops when they are off.
@MainActor final class Engine {
    static let shared = Engine()
    let router = Router()
    let monitor = Monitor()
    let heat = HeatMonitor()
    let library = LibraryModel()
    let network = NetworkMonitor()
    let permissions = Permissions()
    let guide: Guide
    let speed: SpeedTest
    let blocker: Blocker
    let guardian = Guardian()
    let talk = Talk()
    let links = Links()
    let alerts = Alerts()
    let health: Health
    let sentinel = Sentinel()
    let seeker = Seeker()

    private enum Pace { case rest, slow, full }
    private var pace = Pace.rest
    private var loops = [Task<Void, Never>]()
    var window = false { didSet { adjust() } }
    var panel = false { didSet { adjust() } }
    var number = false { didSet { adjust() } }
    /// Brings the window back from anywhere, as from a notification. The views know how.
    var openMain: () -> Void = {}

    private init() {
        var test: String?
        #if DEBUG
            test = ProcessInfo.processInfo.environment["BRISA_TEST_HOME"]
        #endif
        guide = Guide(permissions: permissions)
        speed = SpeedTest(store: test == nil ? .standard : nil)
        blocker = Blocker(
            plan: test.map {
                BlockPlan(hosts: $0 + "/hosts", rules: $0 + "/rules", daemon: $0 + "/daemon.plist", live: false)
            } ?? .system, probe: test.map { BlockFileProbe(facts: $0 + "/block-facts.json") }, store: test == nil ? .standard : nil)
        blocker.alarm = { [alerts] title, text in alerts.raise(.block, .warning, title, text) }
        health = Health(file: test.map { URL(fileURLWithPath: $0 + "/health.json") } ?? Health.place)
        health.sensor = { [heat] in heat.reading?.typical(.battery) }
        health.alert = { [alerts] in alerts.raise($0, $1, $2, $3) }
        monitor.visible = false
        sentinel.guardian = guardian
        sentinel.raise = { [alerts] level, title, text in alerts.raise(.threat, level, title, text) }
        alerts.watch?.closed = { [blocker] in blocker.current }
        alerts.isShowing = { NSApp.isActive && AppDelegate.window?.occlusionState.contains(.visible) == true }
        alerts.go = { [router] kind, key in
            router.show(kind, key)
            Engine.shared.openMain()
            AppDelegate.dock(true)
        }
        if test == nil {
            seeker.access = { [permissions] in
                Seeker.Access(everything: permissions.disk == .on, common: permissions.folders == .on)
            }
        }
    }

    /// The number in the menu bar is a setting, so it follows the settings.
    func follow() {
        sync()
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { Engine.shared.sync() } }
    }
    private func sync() {
        if number != Preference.showsNumber { number.toggle() }
    }

    private func adjust() {
        let new: Pace = window || panel ? .full : number ? .slow : .rest
        monitor.visible = new == .full
        guard new != pace else { return }
        pace = new
        loops.forEach { $0.cancel() }
        let seconds: Double = new == .full ? 3 : 10
        loops =
            new == .rest
            ? []
            : [
                Task { [monitor] in await monitor.run(every: seconds) },
                Task { [heat] in await heat.run(while: true, every: seconds) },
            ]
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Engine.shared.follow()
        Engine.shared.alerts.start()
        Engine.shared.health.start()
        Engine.shared.sentinel.start()
        Engine.shared.blocker.start()
        // Opened by macOS together with the session: only the menu bar, without a window in the way.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let session = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if session && Preference.staysInMenuBar {
            DispatchQueue.main.async { Self.window?.close() }
        }
        #if DEBUG
            // The interface tests start from the same size, whatever the last window was.
            if ProcessInfo.processInfo.environment["BRISA_TEST_HOME"] != nil {
                DispatchQueue.main.async { Self.window?.fill(NSSize(width: 1200, height: 800)) }
            }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        Engine.shared.guardian.leave()
        Engine.shared.talk.history.settle()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Preference.staysInMenuBar
    }

    static var window: NSWindow? { NSApp.windows.first { $0.title == "Brisa" && $0.styleMask.contains(.titled) } }

    /// Without a window there is nothing to show in the Dock.
    static func dock(_ shown: Bool) {
        let policy: NSApplication.ActivationPolicy = shown || !Preference.staysInMenuBar ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if shown { NSApp.activate() }
    }
}

#if DEBUG
    extension NSWindow {
        fileprivate func fill(_ wanted: NSSize) {
            guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
            let size = NSSize(width: min(wanted.width, area.width), height: min(wanted.height, area.height))
            setFrame(
                NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
                display: true)
        }
    }
#endif

/// Opening with the session is a setting of macOS, and it is macOS that knows whether it is on.
@MainActor @Observable final class LoginItem {
    private(set) var on = SMAppService.mainApp.status == .enabled
    private(set) var problem: String?

    func set(_ value: Bool) {
        problem = nil
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "macOS did not accept it. Look for Brisa in Login Items."
        }
        refresh()
        if value && !on && problem == nil { problem = "Allow Brisa in Login Items to finish." }
    }
    func refresh() { on = SMAppService.mainApp.status == .enabled }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// The switches of the app, in the Settings window and in the panels.
struct Preferences: View {
    @AppStorage(Preference.menuBar) private var menuBar = true
    @AppStorage(Preference.menuValue) private var value = MenuValue.icon
    @AppStorage(Preference.fahrenheit) private var fahrenheit = false
    @AppStorage(Soundboard.setting) private var sounds = true
    @Environment(Permissions.self) private var permissions
    @Environment(Router.self) private var router
    @Environment(Talk.self) private var talk
    @Environment(\.openWindow) private var openWindow
    @State private var login = LoginItem()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Keep in the menu bar", isOn: $menuBar).accessibilityIdentifier("keep-in-menu-bar")
            HStack {
                Text("Show beside the icon").secondaryText()
                Spacer()
                PillMenu(label: "Show beside the icon", title: value.rawValue) {
                    Picker("Show beside the icon", selection: $value) {
                        ForEach(MenuValue.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                }
            }.disabled(!menuBar).opacity(menuBar ? 1 : 0.4)
            Toggle("Open at login", isOn: Binding(get: { login.on }, set: { login.set($0) }))
            if let problem = login.problem {
                Button(problem) { login.openSettings() }.buttonStyle(.plain).font(Face.text(12))
                    .foregroundStyle(Ink.gold)
            }
            Capsule().fill(Ink.track).frame(height: 1)
            Toggle("Interface sounds", isOn: $sounds)
            Toggle("Temperature in °F", isOn: $fahrenheit)
            Toggle("Keep conversations with AI", isOn: Bindable(talk.history).keeps).accessibilityIdentifier("keep-conversations")
            AlertSettings()
            Capsule().fill(Ink.track).frame(height: 1)
            HStack {
                Text(permissions.missing ? "Some permissions are missing" : "Permissions").secondaryText()
                Spacer()
                Button("Review") {
                    router.permissions = true
                    openWindow(id: "main")
                }.buttonStyle(LinkStyle())
                    .accessibilityIdentifier("review-permissions")
            }
        }
        .toggleStyle(MarkToggle()).font(Face.text(13)).onAppear { login.refresh() }
    }
}
