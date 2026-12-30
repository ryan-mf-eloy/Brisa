sw_vers
S() { echo; echo "=== $1"; }
S "xprotect bundles"
for b in /private/var/protected/xprotect/XProtect.bundle /Library/Apple/System/Library/CoreServices/XProtect.bundle /System/Library/CoreServices/XProtect.bundle; do
  echo "$b"; ls -la "$b/Contents/Resources" "$b/Contents" 2>&1 | head -40
  defaults read "$b/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null
done
R=/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources
mkdir -p out/xp; cp "$R"/*.plist out/xp/ 2>/dev/null
ls /Library/Apple/System/Library/CoreServices/ /private/var/protected/ 2>&1
S "plist kinds"
python3 - <<'P'
import plistlib,glob,collections
for f in glob.glob('out/xp/*.plist'):
    d=plistlib.load(open(f,'rb')); print(f,type(d).__name__,len(d))
    if isinstance(d,list):
        c=collections.Counter()
        for e in d:
            for m in e.get('Matches',[]):
                c[(m.get('MatchType'),tuple(sorted(m.keys())))]+=1
                for k in m.get('Matches',[]) : c[('sub',tuple(sorted(k.keys())))]+=1
        print(c)
        for e in d[:3]+d[-2:]: print(str(e)[:700])
    else:
        for k,v in d.items(): print(' ',k,type(v).__name__,len(v) if hasattr(v,'__len__') else v, str(v)[:500])
P
S "gk.db"
find /Library/Apple /private/var/protected /private/var/db -maxdepth 7 \( -name "gk*.db*" -o -name "*.yr" -o -name "*.yara" -o -name "gkopaque*" \) 2>/dev/null
G=$(ls $R/gk.db 2>/dev/null); if [ -n "$G" ]; then sqlite3 "file:$G?immutable=1" ".schema" 2>&1 | head -40; for t in $(sqlite3 "file:$G?immutable=1" ".tables"); do echo "$t: $(sqlite3 "file:$G?immutable=1" "select count(*) from $t")"; sqlite3 -header "file:$G?immutable=1" "select * from $t limit 4" | cut -c1-200; done; fi
S "rules left out: with unsupported things"
python3 - <<'P'
import re,glob,os
for f in glob.glob('/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources/*.y*'):
    t=open(f,encoding='utf8',errors='replace').read(); print(f,len(t),'imports',set(re.findall(r'^import .*$',t,re.M)))
    rules=re.split(r'(?m)^(?=(?:private |global )*rule )',t); print(len(rules))
    for r in rules:
        if re.search(r'=\s*/[^/*]',r) or re.search(r'\bfor\b|\bmatches\b|\bcontains\b|base64|\bxor\b|macho\.|\bmath\.|@|int16\(|int32\(|\\\s*\n|<<|>>|&|\|\s*\d|entrypoint| at pe|\bstartswith|\biequals',re.sub(r'\{[^}]*\}','',re.sub(r'"(\\.|[^"])*"','""',r))): print('-----',r[:1800])
P
S "persistence of a runner"
ls -la /Library/LaunchAgents /Library/LaunchDaemons ~/Library/LaunchAgents /Library/StartupItems /Library/PrivilegedHelperTools 2>&1
for f in /Library/LaunchAgents/*.plist /Library/LaunchDaemons/*.plist ~/Library/LaunchAgents/*.plist; do echo "## $f"; plutil -p "$f" 2>/dev/null | head -30; done
S "cron"; crontab -l; ls -la /usr/lib/cron/tabs /private/var/at/tabs /private/var/at/jobs 2>&1; cat /etc/crontab 2>&1; ls -la /etc/periodic/* 2>&1; ls /etc/periodic.conf* /etc/daily.local /etc/weekly.local /etc/monthly.local /etc/rc.local /etc/launchd.conf /etc/rc.common 2>&1
S "profiles"; ls -la ~ | head -60; for f in /etc/zshrc /etc/zprofile /etc/bashrc /etc/profile /etc/zshenv ~/.zshrc ~/.zprofile ~/.zshenv ~/.zlogin ~/.bash_profile ~/.bashrc ~/.profile; do [ -f $f ] && { echo "## $f"; cat $f; }; done
S "configuration profiles"; time profiles list 2>&1 | head; profiles show 2>&1 | head; ls -laR "/Library/Managed Preferences" 2>&1 | head -30
S "browser policy"; ls /Library/Preferences | grep -i -E "chrome|edge|mozilla|firefox|brave|chromium"; find /Applications -path "*distribution*" -maxdepth 6 2>/dev/null | head
S "hosts, proxy, dns"; cat /etc/hosts; scutil --proxy; scutil --dns | head -40; networksetup -listallnetworkservices; ls -la /etc/resolver 2>&1
S "sfltool"; (sfltool dumpbtm < /dev/null > out/btm-user.txt 2>&1 & p=$!; sleep 15; kill $p 2>/dev/null); head -c 3000 out/btm-user.txt; screencapture -x out/after-sfltool.png
sudo sfltool dumpbtm > out/btm-root.txt 2>&1; head -120 out/btm-root.txt; ls -la /private/var/db/com.apple.backgroundtaskmanagement 2>&1
S "launchctl"; launchctl print gui/$(id -u) > out/gui.txt 2>&1; wc -l out/gui.txt; grep -v "com.apple" out/gui.txt | head -80; launchctl print system > out/system.txt 2>&1; wc -l out/system.txt; grep -v com.apple out/system.txt | head -60
time launchctl dumpstate > out/dumpstate.txt 2>&1; ls -la out/dumpstate.txt; launchctl print-disabled gui/$(id -u) | head -30
S "authorization plugins, dylib, others"; ls /Library/Security/SecurityAgentPlugins /Library/QuickLook /Library/Spotlight /Library/Input\ Methods /Library/ScriptingAdditions /Library/Extensions "/Library/Internet Plug-Ins" /etc/pam.d /etc/sudoers.d /etc/ssh 2>&1; ls -la ~/.ssh 2>&1; launchctl getenv DYLD_INSERT_LIBRARIES; systemextensionsctl list 2>&1 | head; defaults read com.apple.loginwindow 2>&1 | head -20; defaults read /Library/Preferences/com.apple.loginwindow 2>&1 | head -20
true

sw_vers
mkdir -p /tmp/Watcher.app/Contents/MacOS ~/Downloads ~/Desktop ~/Library/LaunchAgents
cat > /tmp/w.swift <<'SWIFT'
import CoreServices
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
let log = fopen("/tmp/watch.log", "a")!
func say(_ s: String) { fputs("\(Date().timeIntervalSince1970) \(s)\n", log); fflush(log) }
let home = NSHomeDirectory()
let folders = ["Downloads", "Desktop", "Library/LaunchAgents"].map { home + "/" + $0 } + ["/Applications", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
let mode = CommandLine.arguments.dropFirst().first ?? "watch"
say("start \(mode)")
func codes(_ path: String) {
    var s = stat()
    say("lstat \(path): \(lstat(path, &s)) \(errno) size \(s.st_size)")
    say("getxattr: \(getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)) errno \(errno)")
    say("access: \(access(path, R_OK)) errno \(errno)")
}
if mode == "watch" {
    let callback: FSEventStreamCallback = { _, _, count, paths, flags, _ in
        let list = unsafeBitCast(paths, to: NSArray.self) as! [String]
        for i in 0..<count { say("event \(list[i]) \(String(flags[i], radix: 16))") }
    }
    let stream = FSEventStreamCreate(nil, callback, nil, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf))!
    FSEventStreamSetDispatchQueue(stream, .main)
    say("started \(FSEventStreamStart(stream))")
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { codes(home + "/Downloads/probe.txt"); say("stat done") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 24) {
        say("opening"); let h = open(home + "/Downloads/probe.txt", O_RDONLY); say("open \(h) errno \(errno)")
        say("list \(String(describing: try? FileManager.default.contentsOfDirectory(atPath: home + "/Downloads")))")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { say("end"); exit(0) }
    dispatchMain()
}

SWIFT
swiftc -o /tmp/Watcher.app/Contents/MacOS/Watcher /tmp/w.swift 2>&1 | head
cat > /tmp/Watcher.app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.watcher</string><key>CFBundleExecutable</key><string>Watcher</string><key>CFBundleName</key><string>Watcher</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/><key>NSDownloadsFolderUsageDescription</key><string>Test</string></dict></plist>
P
codesign -f -s - /tmp/Watcher.app
open -n /tmp/Watcher.app --args watch
sleep 5; echo hello > ~/Downloads/probe.txt; xattr -w com.apple.quarantine "0083;5f3b0000;Safari;ABC" ~/Downloads/probe.txt; echo x > ~/Desktop/d.txt; echo x > ~/Library/LaunchAgents/x.test; echo x > /Applications/x.test
mkdir /tmp/T.app; ditto /tmp/Watcher.app /Applications/T.app; cp ~/Downloads/probe.txt ~/Downloads/a.crdownload; mv ~/Downloads/a.crdownload ~/Downloads/a.zip
sleep 4; screencapture -x out/w1.png; sleep 6; screencapture -x out/w2.png; sleep 14; screencapture -x out/w3.png; cat /tmp/watch.log
log show --last 2m --style compact --predicate 'process == "tccd" AND eventMessage CONTAINS "org.example.watcher"' 2>/dev/null | cut -c1-260 | head -30
rm -rf /Applications/T.app /Applications/x.test ~/Desktop/d.txt ~/Library/LaunchAgents/x.test
