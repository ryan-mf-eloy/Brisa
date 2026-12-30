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
build && tests BrisaTests/AlertTests BrisaTests/MacIntegrationTests BrisaUITests/AlertsFlowTests BrisaUITests/NavigationTests BrisaUITests/CleanupFlowTests/testMenuBarPanelWithoutTheWindow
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
# A bad day on a real Mac, made on purpose: every reading here is real, and the app is the Release build.
sw_vers -productVersion; uname -m
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release -destination platform=macOS -derivedDataPath DerivedData build > out/release.log 2>&1; tail -1 out/release.log
APP=$PWD/DerivedData/Build/Products/Release/Brisa.app; ID=org.brisa.Brisa
LIST="$HOME/Library/Application Support/org.brisa.app/alerts.json"
see() { python3 - "$LIST" <<'P'
import json,sys,os,time
p=sys.argv[1]
if not os.path.exists(p): print("  no list yet"); sys.exit()
for n in reversed(json.load(open(p))['notes']):
    t=lambda x: time.strftime('%T',time.localtime(x+978307200))
    print("  ",t(n['date']),'to',t(n['ended']) if n.get('ended') else 'now     ',n['title'],'|',n['text'])
P
}
spent() { ps -o time= -p $1 | awk -F'[:.]' '{print ($1*60+$2)*1000+$3*10}'; }
start() { defaults write $ID permissionsSeen -bool YES; open -n "$APP"; sleep 8; PID=$(pgrep -x Brisa); osascript -e 'tell application "System Events" to tell process "Brisa" to keystroke "w" using command down'; sleep 4; osascript -e 'tell application "System Events" to tell process "Brisa" to count windows'; }
stop() { kill $PID; sleep 2; }
defaults write $ID alerts -bool YES; rm -f "$LIST"
start; date +%T; sleep 65
echo "$(date +%T) memory: real pressure"; (memory_pressure -l critical > out/pressure.txt 2>&1 &); for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 5; echo "$(date +%T) level $(sysctl -n kern.memorystatus_vm_pressure_level)"; done; pkill memory_pressure; see
cat > tun.c <<'C'
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/kern_control.h>
#include <sys/sys_domain.h>
#include <net/if_utun.h>
int main(){int f=socket(PF_SYSTEM,SOCK_DGRAM,SYSPROTO_CONTROL);struct ctl_info i={0};strlcpy(i.ctl_name,UTUN_CONTROL_NAME,sizeof i.ctl_name);ioctl(f,CTLIOCGINFO,&i);struct sockaddr_ctl a={sizeof a,AF_SYSTEM,AF_SYS_CONTROL,i.ctl_id,78};if(connect(f,(void*)&a,sizeof a)){perror("utun");return 1;}puts("utun77");fflush(stdout);sleep(100);}
C
clang tun.c -o tun; (sudo ./tun &) ; sleep 1; sudo ifconfig utun77 10.9.9.1 10.9.9.2 up; sudo route -q add -net 192.0.2.0/24 10.9.9.2
echo "$(date +%T) vpn on"; while ifconfig utun77 > /dev/null 2>&1; do sleep 1; done; echo "$(date +%T) vpn gone"; sleep 50; see
echo "$(date +%T) heat level of macOS: 3"; sudo notifyutil -s com.apple.system.thermalpressurelevel 3 -p com.apple.system.thermalpressurelevel > /dev/null; sleep 95; sudo notifyutil -s com.apple.system.thermalpressurelevel 0 -p com.apple.system.thermalpressurelevel > /dev/null; echo "$(date +%T) heat level 0"; see; sleep 150; see
stop
