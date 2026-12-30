# The Notification Center is off on these machines, and it keeps the banners while the screen is recorded.
launchctl enable gui/$(id -u)/com.apple.notificationcenterui.agent
defaults read com.apple.ncprefs >/dev/null 2>&1 || defaults write com.apple.ncprefs version -int 1
cat > dnd.py <<'P'
import plistlib,subprocess
r=subprocess.run(['defaults','export','com.apple.ncprefs','-'],capture_output=True).stdout
d=plistlib.loads(r) if r.strip() else {}
p=plistlib.loads(d['dnd_prefs']) if d.get('dnd_prefs') else {}
print('dnd before',p)
p.update({'dndMirrored':False,'dndDisplayLock':False,'dndDisplaySleep':False})
subprocess.run(['defaults','write','com.apple.ncprefs','dnd_prefs','-data',plistlib.dumps(p,fmt=plistlib.FMT_BINARY).hex()])
P
python3 dnd.py; rm dnd.py; killall usernoted 2>/dev/null
launchctl bootstrap gui/$(id -u) /System/Library/LaunchAgents/com.apple.notificationcenterui.plist 2>/dev/null; launchctl kickstart -k gui/$(id -u)/com.apple.notificationcenterui.agent; sleep 4; pgrep -l NotificationCenter; sw_vers -productVersion
python3 - <<'P'
def edit(p, pairs):
    s=open(p).read()
    for a,b in pairs:
        assert s.count(a)==1, (p, s.count(a), a[:80])
        s=s.replace(a,b)
    open(p,'w').write(s)
edit('Brisa/Services/Alerts.swift', [
('''            let info = response.notification''','''            NSLog("BRISADIAG received %@", response.actionIdentifier)
            let info = response.notification'''),
('''        let note = notes.first { $0.id.uuidString == id }
''','''        let note = notes.first { $0.id.uuidString == id }
        NSLog("BRISADIAG answer note %@", note?.title ?? "none")
'''),
])
edit('Brisa/App/Engine.swift', [
('''            Engine.shared.openMain()
            AppDelegate.dock(true)
''','''            NSLog("BRISADIAG windows before %@", NSApp.windows.map { "\\($0.title) \\($0.isVisible)" }.joined(separator: " | "))
            Engine.shared.openMain()
            NSLog("BRISADIAG windows after open %@", NSApp.windows.map { "\\($0.title) \\($0.isVisible)" }.joined(separator: " | "))
            AppDelegate.dock(true)
            Task { try? await Task.sleep(for: .seconds(2)); NSLog("BRISADIAG windows later %@", NSApp.windows.map { "\\($0.title) \\($0.isVisible)" }.joined(separator: " | "))
                Engine.shared.openLabel()
                try? await Task.sleep(for: .seconds(2)); NSLog("BRISADIAG windows with the label %@", NSApp.windows.map { "\\($0.title) \\($0.isVisible)" }.joined(separator: " | ")) }
'''),
('''    var openMain: () -> Void = {}
''','''    var openMain: () -> Void = {}
    var openLabel: () -> Void = {}
''')])
edit('Brisa/Features/MenuBar/MenuPanel.swift', [('''        .onAppear { Engine.shared.openMain =''','''        .onAppear { NSLog("BRISADIAG label appeared"); Engine.shared.openLabel = { [openWindow] in openWindow(id: "main") }; Engine.shared.openMain =''')])
P
build && tests BrisaUITests/AlertsFlowTests/testNotificationsOfMacOS
log show --last 6m --predicate 'process == "Brisa" AND eventMessage CONTAINS "BRISADIAG"' --style compact | cut -c1-260 | tail -40
for f in ~/Library/Logs/DiagnosticReports/Brisa*.ips; do [ -f "$f" ] && python3 - "$f" <<'P'
import json,sys
t=open(sys.argv[1]).read().split('\n',1)[1]; d=json.loads(t); print(d.get('exception'),d.get('termination'),d.get('asi'))
i=d['usedImages']; th=d['threads'][d['faultingThread']]
for f in th['frames'][:14]: print('  ',i[f['imageIndex']].get('name'),f.get('symbol'))
P
done
