sw_vers
R=/private/var/protected/xprotect/XProtect.bundle/Contents/Resources
python3 - <<'P'
import re
t=open('/private/var/protected/xprotect/XProtect.bundle/Contents/Resources/XProtect.yara',encoding='utf8',errors='replace').read()
rules=re.split(r'(?m)^(?=(?:private |global )*rule )',t)
print('=== names')
for r in rules:
    n=re.match(r'(?:private |global )*rule\s+(\w+)',r); d=re.search(r'description\s*=\s*"([^"]*)"',r)
    if n: print(n.group(1),'|',d.group(1) if d else '-','|', 'SCRIPT' if '23 21' in r or '#!' in r else '')
print('=== five')
for r in rules:
    if re.match(r'rule (XProtect_MACOS_DUBROBBER_G|XProtect_MACOS_DOLITTLE_HJK|XProtect_MACOS_SHEEPSWAP_OBF_C|macos_adload_shell_script_obfuscation|XProtect_MACOS_DOLITTLE_DOFCONSH)\b',r): print(r[-2200:]); print('-------')
P
echo "=== gk"; cp $R/gk.db /tmp/gk.db; sqlite3 /tmp/gk.db "select hash_type,flags,length(hash),count(*) from blocked_hashes group by 1,2,3; select flags,count(*) from blocked_teams group by 1; select * from blocked_teams;" | tr '\n' ' '
echo; echo "=== btm"; cp /private/var/db/com.apple.backgroundtaskmanagement/BackgroundItems-v*.btm /tmp/b.btm; plutil -convert xml1 -o out/btm.xml /tmp/b.btm; wc out/btm.xml
echo "=== tcc"; for d in "/Library/Application Support/com.apple.TCC/TCC.db" "$HOME/Library/Application Support/com.apple.TCC/TCC.db"; do echo "$d"; sudo sqlite3 "$d" "select service,client,auth_value,auth_reason from access" ; done
csrutil status
cat > /tmp/s.sh <<'S'
#!/bin/bash
ls ~/Documents ~/Downloads > /tmp/ls.txt 2>&1
S
mkdir -p /tmp/R.app/Contents/MacOS; cat > /tmp/r.c <<'C'
#include <stdio.h>
#include <fcntl.h>
#include <errno.h>
#include <dirent.h>
#include <unistd.h>
#include <string.h>
int main(){FILE*f=fopen("/tmp/r.log","w");const char*p[]={"/Users/runner/Documents","/Users/runner/Downloads","/Users/runner/Library/Mail","/Users/runner/Library/Safari","/Users/runner/.Trash","/private/var/db/com.apple.backgroundtaskmanagement/BackgroundItems-v13.btm","/private/var/db/com.apple.backgroundtaskmanagement/BackgroundItems-v16.btm","/Library/Application Support/com.apple.TCC/TCC.db","/private/var/at/tabs","/private/var/db/SystemPolicyConfiguration/XProtect.bundle/Contents/Resources/gk.db","/private/var/protected/xprotect/XPdb"};
for(int i=0;i<11;i++){int h=open(p[i],O_RDONLY);fprintf(f,"%s %d %s\n",p[i],h,h<0?strerror(errno):"ok");fflush(f);if(h>=0)close(h);}return 0;}
C
clang -o /tmp/R.app/Contents/MacOS/R /tmp/r.c; printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.example.reader</string><key>CFBundleExecutable</key><string>R</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>' > /tmp/R.app/Contents/Info.plist; codesign -f -s - /tmp/R.app
open -n /tmp/R.app; sleep 12; cat /tmp/r.log; screencapture -x out/reader.png
log show --last 1m --style compact --predicate 'process == "tccd"' 2>/dev/null | grep -i -E "reader|prompt|AUTHREQ_RESULT" | cut -c1-240 | head -30
echo "=== signatures of installed programs"
time (for a in /Applications/*.app; do codesign -dv "$a" 2>&1 | grep -E "^(TeamIdentifier|Signature)" | tr '\n' ' '; codesign -v "$a" >/dev/null 2>&1; echo "$? $a"; done)
for f in /usr/local/bin/* /opt/homebrew/bin/*; do [ -f "$f" ] && file -b "$f" | grep -q Mach-O && codesign -dv "$f" 2>&1 | grep -E "^(Signature|TeamId|CodeDirectory)" | sed -E 's/.*flags=([^ ]*).*/\1/' | tr '\n' ' ' && echo; done | sort | uniq -c | sort -rn | head -20
echo "=== how login items look"; ls "$HOME/Library/Application Support/com.apple.backgroundtaskmanagementagent" 2>&1; launchctl print gui/501/com.veertu.anka.addons.copypaste | head -30
echo "=== fake dialogs"; mkdir -p /tmp/as; cat > /tmp/as/a.applescript <<'A'
display dialog "Hello" default answer "" with hidden answer with title "Test"
do shell script "echo hello world"
A
osacompile -o /tmp/as/a.scpt /tmp/as/a.applescript; osacompile -x -o /tmp/as/x.scpt /tmp/as/a.applescript; osacompile -o /tmp/as/A.app /tmp/as/a.applescript; base64 -i /tmp/as/a.scpt; echo ===; base64 -i /tmp/as/x.scpt; find /tmp/as/A.app
osacompile -l JavaScript -o /tmp/as/j.scpt -e 'var app=Application.currentApplication();app.includeStandardAdditions=true;app.doShellScript("echo hello")'; base64 -i /tmp/as/j.scpt
