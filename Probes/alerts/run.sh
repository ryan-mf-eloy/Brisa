mkdir -p out r; cd r
sw_vers; uname -m; xcodebuild -version | head -1; ls -d /Applications/Xcode*.app
SDK=$(xcrun --show-sdk-path)
sed -n '/^struct.*xtcpcb64/,/^};/p' $SDK/usr/include/netinet/tcp_var.h | head -60
sed -n '/^struct.*xinpcb64/,/^};/p' $SDK/usr/include/netinet/in_pcb.h | head -50
cat > wires.swift <<'S'
import Darwin
import Foundation
struct Wire { let key: String, host: String; let state: Int32, again: Int32; let delay: Double; let heard: UInt32 }
func wires() -> [Wire] {
  var size = 0
  guard sysctlbyname("net.inet.tcp.pcblist64", nil, &size, nil, 0) == 0, size > 0 else { return [] }
  size += size / 4 + 4096
  var bytes = [UInt8](repeating: 0, count: size)
  guard sysctlbyname("net.inet.tcp.pcblist64", &bytes, &size, nil, 0) == 0 else { return [] }
  var list = [Wire]()
  bytes.withUnsafeBytes { raw in
    var at = Int(raw.loadUnaligned(as: UInt32.self))
    while at + MemoryLayout<xtcpcb64>.size <= size {
      let length = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
      guard length >= MemoryLayout<xtcpcb64>.size else { break }
      let item = raw.loadUnaligned(fromByteOffset: at, as: xtcpcb64.self)
      at += length
      let four = item.xt_inpcb.inp_vflag & 1 != 0
      var text = [CChar](repeating: 0, count: 64)
      if four { var a = item.xt_inpcb.inp_dependfaddr.inp46_foreign.ia46_addr4; inet_ntop(AF_INET, &a, &text, 64) }
      else { var a = item.xt_inpcb.inp_dependfaddr.inp6_foreign; inet_ntop(AF_INET6, &a, &text, 64) }
      let host = String(cString: text)
      list.append(Wire(key: "\(item.xt_inpcb.inp_lport)-\(host)-\(item.xt_inpcb.inp_fport)", host: host, state: item.t_state, again: item.t_rxtshift, delay: Double(item.t_srtt) / 32, heard: item.t_rcvtime))
    }
  }
  return list
}
print("size", MemoryLayout<xtcpcb64>.size, MemoryLayout<xinpcb64>.size)
var old = [String: Wire]()
for round in 0..<(Int(CommandLine.arguments.dropFirst().first ?? "1") ?? 1) {
  let start = DispatchTime.now().uptimeNanoseconds
  let now = wires().filter { !["0.0.0.0", "::", "127.0.0.1", "::1"].contains($0.host) }
  let cost = (DispatchTime.now().uptimeNanoseconds - start) / 1000
  let heard = now.filter { w in w.state == 4 && (old[w.key].map { $0.heard != w.heard || $0.state != 4 } ?? !old.isEmpty) }
  let stuck = now.filter { $0.again > 0 }
  print(Date().formatted(date: .omitted, time: .standard), "all \(now.count) heard \(heard.count) stuck \(stuck.count) of \(Set(stuck.map(\.host)).count) hosts, us \(cost)", round % 4 == 0 ? now.prefix(6).map { "\($0.state)/\($0.again)/\(Int($0.delay))ms/\($0.heard)" } : [])
  fflush(stdout)
  old = Dictionary(now.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
  if round > 0 { sleep(3) }
}
S
swiftc -O wires.swift -o wires 2>&1 | head -30; ./wires 2
echo "=== an outage"
(for i in $(seq 1 40); do curl -m 6 -so /dev/null https://www.apple.com/library/test/success.html; echo "$(date +%T) curl $?"; sleep 1; done > curls.txt) &
(sleep 12; sudo dnctl pipe 7 config plr 1; printf 'dummynet out proto {tcp udp icmp} from any to any pipe 7\ndummynet in proto {tcp udp icmp} from any to any pipe 7\n' | sudo pfctl -f - 2>/dev/null; sudo pfctl -E 2>/dev/null; echo "$(date +%T) outage begins"; sleep 40; sudo pfctl -d 2>/dev/null; sudo pfctl -f /etc/pf.conf 2>/dev/null; echo "$(date +%T) outage ends"
 sleep 15; sudo dnctl pipe 7 config plr 0.25 delay 200; printf 'dummynet out proto {tcp udp icmp} from any to any pipe 7\ndummynet in proto {tcp udp icmp} from any to any pipe 7\n' | sudo pfctl -f - 2>/dev/null; sudo pfctl -E 2>/dev/null; echo "$(date +%T) bad line begins"; sleep 40; sudo pfctl -d 2>/dev/null; sudo pfctl -f /etc/pf.conf 2>/dev/null; echo "$(date +%T) bad line ends") &
./wires 42
wait; cat curls.txt | tr '\n' ' '
printf 'GET /hotspot-detect.html HTTP/1.0\r\nHost: captive.apple.com\r\nUser-Agent: Brisa\r\nConnection: close\r\n\r\n' | nc -w 5 captive.apple.com 80 | head -20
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
let log = CommandLine.arguments[1]
func say(_ t: String) { let l = "\(Date().formatted(date: .omitted, time: .standard)) \(t)\n"; if let h = FileHandle(forWritingAtPath: log) { h.seekToEndOfFile(); h.write(Data(l.utf8)); try? h.close() } else { try? l.write(toFile: log, atomically: true, encoding: .utf8) } }
@MainActor final class D: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  func applicationDidFinishLaunching(_ n: Notification) {
    let c = UNUserNotificationCenter.current(); c.delegate = self
    Task { @MainActor in
      func status(_ when: String) async { let s = await c.notificationSettings(); say("\(when): status \(s.authorizationStatus.rawValue) alert \(s.alertSetting.rawValue) style \(s.alertStyle.rawValue) sound \(s.soundSetting.rawValue)") }
      await status("before")
      Task { do { say("answer \(try await c.requestAuthorization(options: [.alert, .sound]))") } catch { say("refused: \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)") }; await status("after") }
      for i in 0..<14 { try? await Task.sleep(for: .seconds(5)); await status("t\(i * 5 + 5)")
        if i == 6 { NSApp.setActivationPolicy(.accessory); NSApp.hide(nil) }
        if i == 13 { do { say("second answer \(try await c.requestAuthorization(options: [.alert, .sound]))") } catch { say("second refused: \((error as NSError).domain) \((error as NSError).code)") } }
        if i > 6 { let k = UNMutableNotificationContent(); k.title = "The disk is almost full"; k.body = "Only 4 GB left \(i)."; k.sound = .default; k.threadIdentifier = "space"
        do { try await c.add(UNNotificationRequest(identifier: "space", content: k, trigger: nil)); let d = await c.deliveredNotifications(); say("added, delivered \(d.count)") } catch { say("add: \(error)") } } }
      say("now the pace of a hidden app")
      for _ in 0..<12 { let a = Date(); try? await Task.sleep(for: .seconds(15), tolerance: .seconds(5)); say("slept \(String(format: "%.1f", Date().timeIntervalSince(a)))") }
      NSApp.terminate(nil)
    }
  }
  nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { say("willPresent"); return [.banner, .list, .sound] }
  nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async { say("clicked \(r.notification.request.identifier) \(r.actionIdentifier)") }
}
let app = NSApplication.shared; let d = D(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
S
swiftc -O main.swift -o Hello.app/Contents/MacOS/Hello 2>&1 | grep error; codesign -f -s - -o runtime Hello.app
open -n $PWD/Hello.app --args $PWD/hello.txt; sleep 7
osascript -e 'tell application "System Events" to get name of every process' | tr ',' '\n' | grep -iE 'notif|hello|control|alert'
cat > look.applescript <<'A'
on run argv
tell application "System Events"
 repeat with p in (every process whose name contains "otification")
  log (name of p as text) & " windows " & (count of windows of p)
  repeat with w in windows of p
   set all to entire contents of w
   repeat with e in all
    try
     log (class of e as text) & " | " & (role of e) & " | " & (description of e) & " | " & (name of e as text) & " | " & (value of e as text)
    on error
     try
      log (class of e as text) & " | " & (role of e) & " | " & (description of e)
     end try
    end try
   end repeat
  end repeat
 end repeat
end tell
end run
A
osascript look.applescript 2>&1 | head -50
echo "--- press"; osascript -e 'tell application "System Events" to tell (first process whose name contains "otification") to tell window 1 to perform action "AXShowMenu" of (first UI element whose role is "AXGroup")' 2>&1 | head -3
screencapture -x ../out/ask.png
sleep 40; cat hello.txt; echo "--- banner"; osascript look.applescript 2>&1 | head -50; screencapture -x ../out/banner.png
sleep 200; cat hello.txt | tail -30
cd ..
