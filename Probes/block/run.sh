sw_vers -productVersion; P=/Library/Preferences/SystemConfiguration/preferences.plist; cp $P /tmp/first.plist; plutil -p $P > /tmp/first.txt
echo "== current set"; plutil -extract CurrentSet raw -o - $P; echo; printf 'get /\nd.show\nquit\n' | scutil --prefs | head -8; echo 'show Setup:' | scutil
sudo networksetup -createlocation "Work" populate; plutil -extract CurrentSet raw -o - $P; echo
ids() { plutil -convert json -o - $P | python3 -c "
import json,sys
d=json.load(sys.stdin)
for s,v in d['Sets'].items(): print(s, v['UserDefinedName'], list(v.get('Network',{}).get('Service',{})))
for i,v in d['NetworkServices'].items(): print(' ', i, v.get('UserDefinedName'), v.get('Proxies','NO PROXIES'))"; }
ids
S=$(plutil -extract CurrentSet raw -o - $P); echo "list $S/Network/Service" | scutil --prefs
A=$(echo "list $S/Network/Service" | scutil --prefs | sed -n 's|.*/\([0-9A-Za-z-]*\)$|\1|p' | head -1)
W=$(echo "list /NetworkServices" | scutil --prefs | sed -n 's|.*/NetworkServices/\([0-9A-Za-z-]*\)$|\1|p' | grep -v "$A" | head -1); echo "here $A there $W"
echo "== networksetup on a service without proxies"; printf "remove /NetworkServices/$A/Proxies\ncommit\napply\nquit\n" | sudo scutil --prefs; echo "status $?"; ids | grep $A
sudo networksetup -setautoproxyurl Ethernet http://a.example/x.pac; ids | grep $A
echo "== by id, both locations, none had it"; printf "remove /NetworkServices/$A/Proxies\nremove /NetworkServices/$W/Proxies\ncommit\napply\nquit\n" | sudo scutil --prefs; for i in $A $W; do printf "d.init\nget /NetworkServices/$i/Proxies\nd.add ProxyAutoConfigEnable # 1\nd.add ProxyAutoConfigURLString data:application/x;base64,QUJD==\nset /NetworkServices/$i/Proxies\n"; done > /tmp/do; (cat /tmp/do; printf 'commit\napply\nquit\n') | sudo scutil --prefs; ids; scutil --proxy
echo "== refused"; sudo chflags uchg $P; (cat /tmp/do | sed s/QUJD/REFU/; printf 'commit\napply\nquit\n') | sudo scutil --prefs; echo "status $?"; ids | grep -c REFU; sudo networksetup -setautoproxyurl Ethernet http://b.example/x.pac; echo "networksetup $?"; ids | grep -c b.example; sudo chflags nouchg $P; ls -laO /Library/Preferences/SystemConfiguration/ | head -20
echo "== changed in the middle"; (cat /tmp/do | sed s/QUJD/LATE/; sleep 2; printf 'commit\napply\nquit\n') | sudo scutil --prefs & sleep 1; sudo networksetup -setwebproxystate Ethernet off; sudo networksetup -setproxybypassdomains Ethernet one.example; wait; ids
echo "== back"; sudo networksetup -deletelocation Work; ids; sudo cp /tmp/first.plist /tmp/x.plist; printf "d.init\nd.add ExceptionsList * *.local 169.254/16\nd.add FTPPassive # 1\nset /NetworkServices/$A/Proxies\ncommit\napply\nquit\n" | sudo scutil --prefs; plutil -p $P | diff /tmp/first.txt - && echo "as it was"
