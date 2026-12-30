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
build && tests BrisaUITests/AlertsFlowTests/testNotificationsOfMacOS
echo "=== the answer is no"
python3 - <<'P'
p='BrisaUITests/AlertsFlowTests.swift'; s=open(p).read().rstrip()
s=s[:-1]+'''
    func testRefused() throws {
        let app = try open("story macos")
        app.buttons["settings"].click()
        app.buttons["review-permissions"].click()
        XCTAssertTrue(app.buttons["permissions-done"].waitForExistence(timeout: 5))
        let center = XCUIApplication(bundleIdentifier: "com.apple.notificationcenterui")
        let allow = app.buttons["allow-notifications"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        allow.click()
        sleep(3)
        let banner = center.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Notifications may'")).firstMatch
        if banner.exists {
            banner.hover()
            sleep(1)
            center.descendants(matching: .any).matching(NSPredicate(format: "title == 'Options'")).firstMatch.click()
            sleep(1)
            center.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Don'")).firstMatch.click()
            sleep(2)
        }
        capture(app, "c0-refused")
        XCTAssertEqual(allow.label, "Open Settings")
        allow.click()
        sleep(8)
        screen("c1-refused-settings")
        app.terminate()
    }
}
'''
open(p,'w').write(s)
P
killall NotificationCenter usernoted 2>/dev/null; rm -f ~/Library/Preferences/com.apple.ncprefs.plist; killall cfprefsd usernoted; sleep 3; launchctl kickstart -k gui/$(id -u)/com.apple.notificationcenterui.agent; sleep 3
mv out/tests.log out/tests-1.log
build && tests BrisaUITests/AlertsFlowTests/testRefused
log show --last 8m --predicate "process == \"NotificationCenter\" AND eventMessage CONTAINS \"muted by\"" --style compact | cut -c1-200 | tail
