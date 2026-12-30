sw_vers | tail -2; W=$RUNNER_TEMP/tcc; mkdir -p $W/b out
echo "=== A. a child asks for the app that is open"
cat > $W/b/main.swift <<'S'
import Foundation
typealias Ask = @convention(c) (CFString, CFDictionary?) -> Int32
let ask = unsafeBitCast(dlsym(dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), "TCCAccessPreflight"), to: Ask.self)
let names = ["kTCCServiceSystemPolicyAllFiles", "kTCCServiceSystemPolicyAppBundles", "kTCCServiceSystemPolicyDownloadsFolder"]
func all() -> String { "\(names.map { ask($0 as CFString, nil) })" }
let args = CommandLine.arguments
if args.count == 2, args[1] == "child" { print(all()); exit(0) }
var text = ""
for second in 0..<12 {
    let p = Process(); p.executableURL = Bundle.main.executableURL; p.arguments = ["child"]; let pipe = Pipe(); p.standardOutput = pipe
    let start = Date(); try! p.run(); let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    text += "\(second) itself \(all()) child \(said.trimmingCharacters(in: .newlines)) in \(Int(Date().timeIntervalSince(start) * 1000)) ms\n"
    try? text.write(toFile: args[1], atomically: true, encoding: .utf8); sleep(1)
}
S
A=$W/Probe.app; mkdir -p $A/Contents/MacOS
echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.brisa.Probe</string><key>CFBundleExecutable</key><string>Probe</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>' > $A/Contents/Info.plist
swiftc -o $A/Contents/MacOS/Probe $W/b/main.swift; codesign -f -s - $A 2>/dev/null
open -n -g $A --args $W/live.txt; sleep 4
csreq -r- -b $W/r <<< "$(codesign -d -r- $A 2>/dev/null | sed -n 's/^.*designated => //p')"
for s in AllFiles AppBundles; do sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access(service,client,client_type,auth_value,auth_reason,auth_version,csreq,flags) VALUES('kTCCServiceSystemPolicy$s','org.brisa.Probe',0,2,4,1,X'$(xxd -p $W/r | tr -d '\n')',0)"; done
sleep 11; cat $W/live.txt
echo "=== B. the real app"
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release -destination 'platform=macOS' -derivedDataPath DerivedData ONLY_ACTIVE_ARCH=YES build 2>&1 | grep -E 'error:|\*\* '
Tools/check_permissions.sh DerivedData/Build/Products/Release/Brisa.app; echo "exit $?"
