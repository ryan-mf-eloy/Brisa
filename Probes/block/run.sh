mkdir -p out/scripts; export CI=1; sw_vers -productVersion
BRISA_TIMED=300 BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'testScriptsForTheSystem' 2>&1 | grep -E 'error|Executed' | tail -1
S="$PWD/out/scripts"; date; date +%Z; readlink /etc/localtime
echo "=== timed"; sudo sh $S/timed.sh; sudo cat /Library/LaunchDaemons/org.brisa.blocker.plist | grep -A3 Calendar; head -2 /Library/PrivilegedHelperTools/org.brisa.blocker/list
launchctl print system/org.brisa.blocker | grep -vE '^\s*$' | sed -n '1,75p'
for i in $(seq 1 30); do [ -e /Library/PrivilegedHelperTools/org.brisa.blocker ] || break; sleep 15; done; echo "gone after $i: $(date)"; launchctl print system/org.brisa.blocker 2>&1 | head -3; ls /Library/PrivilegedHelperTools /Library/LaunchDaemons/org.brisa* 2>&1
sudo sh $S/remove.sh
echo "=== phases"; sed -i '' 's/^set -f$/set -f; PS4="+\\$(python3 -c \\"import time;print(round(time.time()%1000,2))\\") "/' $S/apply.sh
sudo sh $S/apply.sh; F=/Library/PrivilegedHelperTools/org.brisa.blocker
time sudo sh $F/Brisa keep; time sudo sh $F/Brisa apply
echo "=== anchors"; sudo pfctl -a com.apple -s Anchors 2>/dev/null; sudo sh $S/remove.sh; echo "-- removed"; sudo pfctl -a com.apple -s Anchors 2>/dev/null; sudo pfctl -s info 2>/dev/null | head -1; sudo pfctl -s References 2>/dev/null
echo "=== networks"
sudo networksetup -createnetworkservice 'Odd "name" $(id) é' Ethernet; sudo networksetup -createnetworkservice "Second" Ethernet; sudo networksetup -setautoproxyurl Second http://127.0.0.1/corp.pac; sudo networksetup -createnetworkservice "Third" Ethernet; sudo networksetup -setautoproxyurl Third 'http://old.example/a.pac?x=1&y=*'; sudo networksetup -setautoproxystate Third off
sudo networksetup -createlocation "Other place" populate; networksetup -listallnetworkservices; networksetup -listlocations
plutil -p /Library/Preferences/SystemConfiguration/preferences.plist > out/before.txt; plutil -p /Library/Preferences/SystemConfiguration/preferences.plist | grep -E 'UserDefinedName|ProxyAuto' 
sudo sh $S/apply.sh; for n in Ethernet 'Odd "name" $(id) é' Second Third; do echo "$n: $(networksetup -getautoproxyurl "$n" | cut -c1-70 | tr '\n' ' ')"; done; sudo cat $F/networks
echo "-- other location"; sudo networksetup -switchtolocation "Other place"; sleep 14; networksetup -listallnetworkservices; networksetup -getautoproxyurl Ethernet | cut -c1-70; sudo cat $F/networks; launchctl print system/org.brisa.blocker | grep -E 'runs|last exit'
sudo networksetup -switchtolocation Automatic; sleep 3; sudo sh $S/remove.sh
plutil -p /Library/Preferences/SystemConfiguration/preferences.plist > out/after.txt; diff out/before.txt out/after.txt && echo "networks exact"; networksetup -getautoproxyurl Third
echo "=== locked hosts"; sudo chflags uchg /etc/hosts; sudo sh $S/apply.sh; echo "exit $?"; dscacheutil -q host -a name www.youtube.com | head -3; sudo sh $S/remove.sh; echo "exit $?"; sudo chflags nouchg /etc/hosts; ls -la $F /etc/hosts*; sudo sh $S/remove.sh; echo "exit $?"; ls $F
echo "=== as a person"; nettop -L 1 -n -x -J state 2>&1 | grep -c '<->'; cat > /tmp/s.swift <<'W'
import Foundation
import ServiceManagement
import SystemConfiguration
print(SMAppService.statusForLegacyPlist(at: URL(fileURLWithPath: "/Library/LaunchDaemons/org.brisa.blocker.plist")).rawValue)
print((SCDynamicStoreCopyProxies(nil) as NSDictionary?)?["ProxyAutoConfigURLString"].map { "\($0)".prefix(60) } ?? "none")
W
sudo sh $S/apply.sh; swiftc /tmp/s.swift -o /tmp/s 2>&1 | grep error; /tmp/s; sudo launchctl disable system/org.brisa.blocker; /tmp/s; launchctl print-disabled system | grep brisa; sudo launchctl enable system/org.brisa.blocker
echo "=== vpn"; sudo ifconfig feth0 create; sudo ifconfig feth1 create; sudo ifconfig feth0 peer feth1; sudo ifconfig feth0 10.9.9.2/24 up; sudo ifconfig feth1 up
printf 'd.init\nd.add Addresses * 10.9.9.2\nd.add SubnetMasks * 255.255.255.0\nd.add Router 10.9.9.1\nd.add InterfaceName feth0\nd.add OverridePrimary # 1\nset State:/Network/Service/FAKE-VPN/IPv4\nd.init\nd.add ServerAddresses * 10.9.9.1\nset State:/Network/Service/FAKE-VPN/DNS\nquit\n' | sudo scutil
sleep 2; echo 'show State:/Network/Global/IPv4' | scutil; scutil --proxy; /tmp/s; swiftc -O /dev/stdin -o /tmp/f <<'W' 2>&1 | grep error
import Foundation
let s = CFNetworkCopySystemProxySettings()!.takeRetainedValue()
print(CFNetworkCopyProxiesForURL(URL(string: "https://studio.youtube.com/")! as CFURL, s).takeRetainedValue())
W
/tmp/f | tr '\n' ' ' | cut -c1-300; echo; dscacheutil -q host -a name www.youtube.com | head -3
printf 'remove State:/Network/Service/FAKE-VPN/IPv4\nremove State:/Network/Service/FAKE-VPN/DNS\nquit\n' | sudo scutil; sudo ifconfig feth0 destroy; sudo ifconfig feth1 destroy; sleep 3; curl -m 8 -so /dev/null -w '%{http_code}\n' https://example.com
sudo sh $S/remove.sh
echo "=== safari flows"
sudo safaridriver --enable; cat > /tmp/z.py <<'P'
import sys, time, subprocess; sys.path.insert(0, "Tools"); import check_block as c
b = c.Browser("safari"); print(b.visit(c.SITE)); time.sleep(3)
print(c.run("sudo nettop -L 1 -n -x -J state 2>/dev/null | grep -A60 WebKi"))
for n in ("www.youtube.com", "youtube.com", "i.ytimg.com", "googlevideo.com"): print(n, c.run("dscacheutil -q host -a name %s | grep _address | tr '\\n' ' '" % n))
print(c.run("cat out/scripts/apply.sh | grep ^near")); b.close()
P
python3 /tmp/z.py
