sw_vers | tail -2
cd ~/Library; for f in Containers "Group Containers" "Application Scripts" Preferences Preferences/ByHost "Saved Application State" HTTPStorages WebKit Cookies LaunchAgents Caches "Application Support" Logs; do echo "== $f"; ls "$f" 2>&1 | grep -vi 'com\.apple\|^apple' | head -60; done
cd "$GITHUB_WORKSPACE"
echo "== identifiers of macOS without apple"
find /System/Library /System/Applications /System/iOSSupport /usr/libexec -name Info.plist -not -path "*/Resources/*.lproj/*" 2>/dev/null | python3 -c '
import sys,plistlib,collections
d=collections.defaultdict(list)
for p in sys.stdin:
    p=p.strip()
    try: i=plistlib.load(open(p,"rb")).get("CFBundleIdentifier")
    except Exception: continue
    if isinstance(i,str) and "." in i and "apple" not in i.lower().split("."): d[i].append(p)
for i in sorted(d): print(i,"|",d[i][0][:150])'
echo "== groups of macOS without apple"
{ find /System/Applications /System/Library/CoreServices /System/Library/ExtensionKit /System/Library/PrivateFrameworks /System/Library/Frameworks /System/iOSSupport \( -name "*.app" -o -name "*.appex" -o -name "*.xpc" \) 2>/dev/null; } | while read p; do codesign -d --entitlements - --xml "$p" 2>/dev/null | python3 -c '
import sys,plistlib
try: e=plistlib.loads(sys.stdin.buffer.read())
except Exception: sys.exit()
for k in ("com.apple.security.application-groups","com.apple.developer.associated-application-identifier"):
    v=e.get(k) or []
    for g in ([v] if isinstance(v,str) else v):
        if "apple" not in g.lower().split("."): print(g)'; done | sort | uniq -c
true
