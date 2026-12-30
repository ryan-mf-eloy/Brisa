mkdir -p out r; cd r
sw_vers; uname -m; id -un
echo "=== who may know about the connection"
scutil <<< "list" | sed 's/.*= //' | grep -iE 'captive|network|dns|reach' | head -80
echo "--- nwi"; scutil --nwi
echo "--- sysctls"; sysctl net.inet.tcp 2>/dev/null | grep -iE 'stats|disable|pcbcount|probe' | head -20
netstat -s -p tcp | head -30
IF=$(route -n get default | awk '/interface/{print $2}'); GW=$(route -n get default | awk '/gateway/{print $2}'); echo "way out $IF"
echo "--- ifconfig -v"; ifconfig -v $IF | sed -E 's/[0-9a-f]{2}(:[0-9a-f]{2}){5}/xx/g'
echo "--- arp"; arp -a -n -x 2>&1 | sed -E 's/([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}/xx/g' | head -8; arp -a -n -l 2>&1 | sed -E 's/([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}/xx/g' | head -8
SDK=$(xcrun --show-sdk-path); echo "SDK $SDK"; xcodebuild -version
grep -n "xtcpcb64" -r $SDK/usr/include/netinet/*.h | head; grep -n "xinpcb64" -r $SDK/usr/include/netinet/*.h | head
sed -n '/^struct xtcpcb64/,/^};/p' $SDK/usr/include/netinet/tcp_var.h
grep -rn "tcp_var\|in_pcb" $SDK/usr/include/*.modulemap $SDK/usr/include/**/*.modulemap | head
cat > pcb.c <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/socketvar.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <netinet/in_pcb.h>
#include <netinet/tcp.h>
#include <netinet/tcp_var.h>
#include <netinet/tcp_fsm.h>
#include <mach/mach_time.h>
#include <arpa/inet.h>
#include <errno.h>
int main(int c, char **v) {
  int rounds = c > 1 ? atoi(v[1]) : 1;
  struct tcpstat s; size_t n = sizeof s; memset(&s, 0, sizeof s);
  int r = sysctlbyname("net.inet.tcp.stats", &s, &n, 0, 0);
  printf("tcp.stats %d %d attempts %u connects %u sent %u again %u\n", r, errno, s.tcps_connattempt, s.tcps_connects, s.tcps_sndpack, s.tcps_sndrexmitpack);
  for (int k = 0; k < rounds; k++) {
    struct timeval a, b; gettimeofday(&a, 0);
    size_t len = 0; if (sysctlbyname("net.inet.tcp.pcblist64", 0, &len, 0, 0)) { perror("pcblist64"); return 1; }
    len += len / 4; char *buf = malloc(len);
    if (sysctlbyname("net.inet.tcp.pcblist64", buf, &len, 0, 0)) { perror("pcblist64"); return 1; }
    struct xinpgen *g = (void *)buf; int all = 0, est = 0, syn = 0, out = 0, retry = 0; long rtt = 0;
    char list[2000] = "";
    for (char *p = buf + g->xig_len; p < buf + len; ) {
      struct xtcpcb64 *t = (void *)p; if (t->xt_len <= sizeof(struct xinpgen)) break; p += t->xt_len; all++;
      struct xinpcb64 *i = &t->xt_inpcb; int four = i->inp_vflag & INP_IPV4;
      unsigned f = ntohl(i->inp_faddr.s_addr); int local = four ? (f >> 24 == 127 || f == 0) : (IN6_IS_ADDR_LOOPBACK(&i->in6p_faddr) || IN6_IS_ADDR_UNSPECIFIED(&i->in6p_faddr));
      if (local) continue; out++;
      if (t->t_state == TCPS_ESTABLISHED) { est++; rtt += t->t_srtt; } if (t->t_state == TCPS_SYN_SENT) syn++; if (t->t_rxtshift) retry++;
      if (strlen(list) < 1800) sprintf(list + strlen(list), " [st%d shift%d srtt%d rcv%u nxt%u una%u max%u port%d pid?%d]", t->t_state, t->t_rxtshift, t->t_srtt, t->t_rcvtime, t->rcv_nxt, t->snd_una, t->snd_max, ntohs(i->inp_fport), 0);
    }
    free(buf); gettimeofday(&b, 0);
    printf("%d all %d outside %d est %d syn %d retry %d rtt %ld us %ld |%s\n", k * 3, all, out, est, syn, retry, est ? rtt / est : 0, (b.tv_sec - a.tv_sec) * 1000000L + b.tv_usec - a.tv_usec, k % 3 == 0 ? list : "");
    fflush(stdout); if (k + 1 < rounds) sleep(3);
  }
}
C
clang -O pcb.c -o pcb && ./pcb 1
echo "--- nettop"; time nettop -L 1 -n -x -t external -J state,rx_dupe,rx_ooo,re-tx,rtt_avg,bytes_in,bytes_out 2>&1 | head -20
echo "=== an outage"
sudo sysctl net.inet.tcp.disable_access_to_stats
(for i in $(seq 1 30); do curl -m 6 -so /dev/null https://www.apple.com/library/test/success.html; echo "$(date +%T) curl $?"; sleep 1; done > curls.txt) &
(sleep 12; sudo dnctl pipe 7 config plr 1; printf 'dummynet out proto {tcp udp icmp} from any to any pipe 7\ndummynet in proto {tcp udp icmp} from any to any pipe 7\n' | sudo pfctl -f - 2>/dev/null; sudo pfctl -E 2>/dev/null; echo "$(date +%T) outage begins"; sleep 40; sudo pfctl -d 2>/dev/null; sudo pfctl -f /etc/pf.conf 2>/dev/null; echo "$(date +%T) outage ends") &
(for i in $(seq 1 14); do echo "$(date +%T) dns $( { time dscacheutil -q host -a name www.apple.com >/dev/null; } 2>&1 | grep real) ping $(ping -c1 -t2 $GW >/dev/null 2>&1; echo $?) nwi $(scutil --nwi | grep -c Reachable)"; sleep 5; done > dns.txt) &
./pcb 26
wait; cat curls.txt dns.txt
echo "--- dig at the resolver"; time dig +time=2 +tries=1 apple.com A | grep -E 'status|SERVER' | sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ip/g'
cd ..
echo "=== notifications of an app signed ad hoc"
mkdir -p n/Hello.app/Contents/MacOS; cd n
cat > Hello.app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.brisa.Hello</string><key>CFBundleName</key><string>Hello</string><key>CFBundleExecutable</key><string>Hello</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>NSPrincipalClass</key><string>NSApplication</string></dict></plist>
P
cat > main.swift <<'S'
import AppKit
import UserNotifications
let log = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/hello.txt"
func say(_ t: String) { let l = "\(Date().formatted(date: .omitted, time: .standard)) \(t)\n"; if let h = FileHandle(forWritingAtPath: log) { h.seekToEndOfFile(); h.write(Data(l.utf8)); try? h.close() } else { try? l.write(toFile: log, atomically: true, encoding: .utf8) } }
final class D: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  func applicationDidFinishLaunching(_ n: Notification) {
    let c = UNUserNotificationCenter.current(); c.delegate = self
    Task { @MainActor in
      func status(_ when: String) async { let s = await c.notificationSettings(); say("\(when): status \(s.authorizationStatus.rawValue) alert \(s.alertSetting.rawValue) style \(s.alertStyle.rawValue) sound \(s.soundSetting.rawValue) center \(s.notificationCenterSetting.rawValue) badge \(s.badgeSetting.rawValue)") }
      await status("before")
      Task { do { say("answer \(try await c.requestAuthorization(options: [.alert, .sound]))") } catch { say("refused: \(error) \((error as NSError).domain) \((error as NSError).code)") }; await status("after") }
      for i in 0..<16 { try? await Task.sleep(for: .seconds(5)); await status("t\(i * 5 + 5)")
        let k = UNMutableNotificationContent(); k.title = "The disk is almost full"; k.body = "Only 4 GB left \(i)."; k.sound = .default; k.threadIdentifier = "space"
        do { try await c.add(UNNotificationRequest(identifier: "space", content: k, trigger: nil)); let d = await c.deliveredNotifications(); say("added, delivered \(d.count)") } catch { say("add: \(error)") } }
      NSApp.terminate(nil)
    }
  }
  func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { say("willPresent, active \(await NSApp.isActive)"); return [.banner, .list, .sound] }
  func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async { say("clicked \(r.notification.request.identifier) \(r.actionIdentifier)") }
}
let app = NSApplication.shared; let d = D(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
S
swiftc -O main.swift -o Hello.app/Contents/MacOS/Hello 2>&1 | grep error; codesign -f -s - -o runtime Hello.app; codesign -dv Hello.app 2>&1 | grep -E 'Sign|flags|Auth'
open -n $PWD/Hello.app --args $PWD/hello.txt; sleep 4; screencapture -x ../out/ask.png
osascript -e 'tell application "System Events" to get name of every process whose background only is false' ; osascript -e 'tell application "System Events" to get name of every window of process "NotificationCenter"' ; osascript -e 'tell application "System Events" to tell process "NotificationCenter" to get entire contents of window 1' 2>&1 | tr ',' '\n' | head -40
sleep 8; screencapture -x ../out/ask2.png
cat hello.txt; plutil -p ~/Library/Preferences/com.apple.ncprefs.plist 2>/dev/null | grep -B3 -A12 -i hello | head -40
cd ..
