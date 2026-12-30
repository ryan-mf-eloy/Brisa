launchctl enable gui/$(id -u)/com.apple.notificationcenterui.agent; launchctl bootstrap gui/$(id -u) /System/Library/LaunchAgents/com.apple.notificationcenterui.plist; launchctl kickstart gui/$(id -u)/com.apple.notificationcenterui.agent; sleep 3
python3 - <<'P'
def edit(p, pairs):
    s=open(p).read()
    for a,b in pairs:
        assert s.count(a)==1, (p, s.count(a), a[:80])
        s=s.replace(a,b)
    open(p,'w').write(s)
edit('Brisa/Services/Alerts.swift', [
('''        guard started else { return }
        if isShowing()''','''        guard started else { return }
        NSLog("BRISADIAG announce %@ showing %d active %d", note.title, isShowing() ? 1 : 0, NSApp.isActive ? 1 : 0)
        if isShowing()'''),
('''        guard await Notices.state() == .on else { return false }
''','''        let state = await Notices.state()
        NSLog("BRISADIAG state %@", "\\(state)")
        guard state == .on else { return false }
'''),
('''            UNUserNotificationCenter.current().add(request) { next.resume(returning: $0 == nil) }
''','''            UNUserNotificationCenter.current().add(request) { NSLog("BRISADIAG added %@", "\\(String(describing: $0))"); next.resume(returning: $0 == nil) }
'''),
('''                try? await Task.sleep(for: .seconds(suspense))
''','''                NSLog("BRISADIAG story waits %f", suspense)
                try? await Task.sleep(for: .seconds(suspense))
                NSLog("BRISADIAG story goes on")
'''),
])
edit('Brisa/Services/AlertWatch.swift', [
('''        let seconds = hurry ? 1 : Self.pace
''','''        let seconds = hurry ? 1 : Self.pace
        let began = Date()
        defer { NSLog("BRISADIAG slept %f of %f", Date().timeIntervalSince(began), seconds) }
''')])
s=open('Brisa/Features/Alerts/AlertsView.swift').read()
a=s.index("    var body: some View {\n        Button {\n            alerts.hide()"); b=s.index("    /// The bell moves twice")
new='''    private let variant = ProcessInfo.processInfo.environment["BRISA_VARIANT"] ?? ""
    @State private var frozen = 0
    private var unread: Int { variant == "A" && open ? frozen : alerts.unread }
    var body: some View {
        if variant == "B" {
            HStack(spacing: 0) { button }.accessibilityElement(children: .contain).accessibilityIdentifier("bell-box")
                .popover(isPresented: $open, arrowEdge: .trailing) { list }
        } else if variant == "C" {
            button.popover(isPresented: $open, arrowEdge: .trailing) { list }
        } else if variant == "D" {
            ZStack { Text("").accessibilityHidden(true).popover(isPresented: $open, arrowEdge: .trailing) { list }; button }
        } else {
            button.background { Color.clear.popover(isPresented: $open, arrowEdge: .trailing) { list } }
        }
    }
    private var list: some View { AlertList { open = false }.padding(18).frame(width: 350).foregroundStyle(Ink.text).background(Ink.panel) }
    private var button: some View {
        Button {
            alerts.hide()
            frozen = alerts.unread
            open.toggle()
        } label: {
            Image(systemName: !alerts.on ? "bell.slash" : unread > 0 ? "bell.fill" : "bell")
                .font(.system(size: 14)).foregroundStyle(unread > 0 ? Ink.text : Ink.muted.opacity(0.8)).steady()
                .overlay(alignment: .topTrailing) { AlertCount(count: unread).offset(x: 9, y: -6) }
                .frame(width: 44, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Alerts").accessibilityLabel("Alerts")
        .accessibilityValue(unread == 0 ? "" : "\\(unread) unread").accessibilityIdentifier("alerts")
    }

'''
s=s[:a]+new+s[b:]
open('Brisa/Features/Alerts/AlertsView.swift','w').write(s)
p='BrisaUITests/AlertsFlowTests.swift'; s=open(p).read().rstrip()
s=s[:-1]+'''
    func testVariants() throws {
        for name in ["0", "A", "B", "C", "D"] {
            let app = XCUIApplication()
            app.launchEnvironment["BRISA_TEST_HOME"] = try temporaryHome().path
            app.launchEnvironment["BRISA_TEST_ALERTS"] = "story"
            app.launchEnvironment["BRISA_VARIANT"] = name
            app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
            app.launch()
            sleep(6)
            app.buttons["alerts"].firstMatch.click()
            sleep(1)
            func tree() -> String { app.windows.firstMatch.debugDescription.split(separator: "\\n").filter { $0.contains("lert") || $0.contains("opover") || $0.contains("bell") }.joined(separator: "\\n") }
            print("VARIANT \\(name) BEFORE\\n" + tree())
            app.buttons["alerts-read"].click()
            sleep(2)
            print("VARIANT \\(name) AFTER clear \\(app.buttons["alerts-clear"].exists)\\n" + tree())
            app.terminate()
        }
    }
    func testNap() throws {
        let app = try open("real")
        app.typeKey("w", modifierFlags: .command)
        sleep(150)
        app.terminate()
    }
}
'''
open(p,'w').write(s)
P
build && tests BrisaUITests/AlertsFlowTests/testNotificationsOfMacOS BrisaUITests/AlertsFlowTests/testVariants BrisaUITests/AlertsFlowTests/testNap
sed -n '/VARIANT/,/t = /p' out/tests.log | cut -c1-220
log show --last 15m --predicate 'process == "Brisa" AND eventMessage CONTAINS "BRISADIAG"' --style compact | cut -c1-200 | tail -60
log show --last 15m --predicate '(process == "usernoted" OR process == "NotificationCenter") AND eventMessage CONTAINS "org.brisa"' --style compact | cut -c1-260 | tail -40
