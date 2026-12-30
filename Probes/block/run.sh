mkdir -p out/scripts; export CI=1; sw_vers -productVersion
cat > /tmp/f.swift <<'W'
import Foundation
let s = CFNetworkCopySystemProxySettings()!.takeRetainedValue()
let d = s as NSDictionary
print("keys", d.allKeys.map { "\($0)" }.sorted().joined(separator: " "))
print("route", CFNetworkCopyProxiesForURL(URL(string: "https://studio.youtube.com/")! as CFURL, s).takeRetainedValue())
W
swiftc /tmp/f.swift -o /tmp/f 2>&1 | grep error
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'testScriptsForTheSystem' 2>&1 | grep -E 'error|Executed' | tail -1
S="$PWD/out/scripts"; F=/Library/PrivilegedHelperTools/org.brisa.blocker
echo "=== safari flows"
sudo safaridriver --enable; cat > /tmp/z.py <<'P'
import sys, time, subprocess; sys.path.insert(0, "Tools"); import check_block as c
b = c.Browser("safari"); print(b.visit(c.SITE)); time.sleep(3)
print(c.run("sudo nettop -L 1 -n -x -J state 2>/dev/null | grep -A60 WebKi | head -70"))
for n in ("www.youtube.com", "youtube.com", "i.ytimg.com", "googlevideo.com"): print(n, c.run("dscacheutil -q host -a name %s | grep _address | tr '\\n' ' '" % n))
print(c.run("grep ^near out/scripts/apply.sh")); t = time.time(); print(c.run("sudo sh out/scripts/apply.sh"), time.time() - t)
print(c.run("sudo pfctl -a com.apple/org.brisa.blocker.open -sr 2>/dev/null; sudo cat /Library/PrivilegedHelperTools/org.brisa.blocker/token"))
for i in range(4): print(b.fetch()); time.sleep(2)
print(b.visit(c.SITE)); b.close()
P
python3 /tmp/z.py
echo "=== watch"; r() { launchctl print system/org.brisa.blocker | grep -E '	runs' | tr '\n' ' '; echo "$1"; }
r applied; sleep 12; r "12 s later"; sudo networksetup -createnetworkservice "Later" Ethernet; sleep 15; r "new service"; networksetup -getautoproxyurl Later | cut -c1-60
sudo networksetup -createlocation "Other place" populate; sudo networksetup -switchtolocation "Other place"; sleep 15; r "location"; networksetup -getautoproxyurl Ethernet | cut -c1-60; sudo networksetup -switchtolocation Automatic; sleep 2; sudo networksetup -deletelocation "Other place"; sudo networksetup -removenetworkservice Later; ls -la /private/var/run/resolv.conf
echo "=== vpn"; sudo ifconfig feth0 create; sudo ifconfig feth1 create; sudo ifconfig feth0 peer feth1; sudo ifconfig feth0 10.9.9.2/24 up; sudo ifconfig feth1 up
printf 'd.init\nd.add Addresses * 10.9.9.2\nd.add SubnetMasks * 255.255.255.0\nd.add Router 10.9.9.1\nd.add InterfaceName feth0\nd.add OverridePrimary # 1\nset State:/Network/Service/FAKE-VPN/IPv4\nd.init\nd.add ServerAddresses * 10.9.9.1\nset State:/Network/Service/FAKE-VPN/DNS\nquit\n' | sudo scutil
sleep 3; /tmp/f; dscacheutil -q host -a name www.youtube.com | head -3
printf 'remove State:/Network/Service/FAKE-VPN/IPv4\nremove State:/Network/Service/FAKE-VPN/DNS\nquit\n' | sudo scutil; sudo ifconfig feth0 destroy; sudo ifconfig feth1 destroy; sleep 3; curl -m 8 -so /dev/null -w '%{http_code}\n' https://example.com
echo "=== own static proxy"; sudo networksetup -setsecurewebproxy Ethernet 10.1.1.1 3128; /tmp/f; sudo networksetup -setsecurewebproxystate Ethernet off
sudo sh $S/remove.sh; echo "exit $?"; sudo pfctl -a com.apple -s Anchors 2>/dev/null
echo "=== locked hosts"; sudo chflags uchg /etc/hosts; sudo sh $S/apply.sh; echo "exit $?"; /tmp/f | tail -8 | tr '\n' ' '; sudo sh $S/remove.sh; echo "exit $?"; sudo chflags nouchg /etc/hosts; ls -laO /etc/hosts*; ls $F
echo "=== all"; export BRISA_BROWSERS="chrome safari"; python3 Tools/check_block.py "$S" | grep -v '  ok  '
