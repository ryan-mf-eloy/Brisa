sw_vers; csrutil status
W=$RUNNER_TEMP/tcc; mkdir -p $W out; HERE=$PWD
cat > $W/main.swift <<'S'
import AppKit
import Security
let args = CommandLine.arguments
let out = args[1], seconds = Int(args[2])!
typealias Ask = @convention(c) (CFString, CFDictionary?) -> Int32
let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY)
let ask = handle.flatMap { dlsym($0, "TCCAccessPreflight") }.map { unsafeBitCast($0, to: Ask.self) }
let services = ["kTCCServiceSystemPolicyAllFiles", "kTCCServiceSystemPolicyAppBundles", "kTCCServiceSystemPolicyDownloadsFolder", "kTCCServiceSystemPolicyDocumentsFolder", "kTCCServiceSystemPolicyDesktopFolder"]
var code: SecCode?; var still: SecStaticCode?; var info: CFDictionary?
SecCodeCopySelf([], &code); SecCodeCopyStaticCode(code!, [], &still); SecCodeCopySigningInformation(still!, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
let facts = info as! [String: Any]
var text = "build \(BUILD) flags \(facts[kSecCodeInfoFlags as String] ?? "-") unique \((facts[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined().prefix(12) ?? "-")\n"
func opens(_ p: String) -> Bool { let h = open(NSHomeDirectory() + p, O_RDONLY); if h >= 0 { close(h) }; return h >= 0 }
for second in 0..<max(1, seconds) {
    let start = Date()
    let answers = services.map { ask?($0 as CFString, nil) ?? -9 }
    text += "\(second) \(answers) in \(Int(Date().timeIntervalSince(start) * 1000)) ms, TCC.db \(opens("/Library/Application Support/com.apple.TCC/TCC.db"))\n"
    try? text.write(toFile: out, atomically: true, encoding: .utf8)
    if seconds > 1 { sleep(1) }
}
S
make() { # NUMBER IDENTITY [extra]
  A=$W/Probe.app; rm -rf $A; mkdir -p $A/Contents/MacOS
  cat > $A/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.brisa.Probe</string><key>CFBundleExecutable</key><string>Probe</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
  sed "s/BUILD/$1/" $W/main.swift > $W/build.swift; cp $W/build.swift $W/b/main.swift 2>/dev/null || { mkdir -p $W/b; cp $W/build.swift $W/b/main.swift; }
  swiftc -o $A/Contents/MacOS/Probe $W/b/main.swift 2>&1 | grep error
  codesign -f -s "$2" ${3:+"$3"} ${4:+"$4"} $A 2>&1 | tail -1; codesign -d -r- $A 2>&1 | grep -i designated
}
look() { open -n -W -g $W/Probe.app --args $W/$1.txt ${2:-1}; echo "-- $1"; cat $W/$1.txt; }
TCC="/Library/Application Support/com.apple.TCC/TCC.db"
give() { # SERVICE DB VALUE
  codesign -d -r- $W/Probe.app 2>/dev/null | sed -n 's/^.*designated => //p' > $W/req.txt; csreq -r $W/req.txt -b $W/req.bin; HEX=$(xxd -p $W/req.bin | tr -d '\n')
  local run=""; [ "$2" = "$TCC" ] && run=sudo
  $run sqlite3 "$2" "INSERT OR REPLACE INTO access(service,client,client_type,auth_value,auth_reason,auth_version,csreq,flags) VALUES('$1','org.brisa.Probe',0,$3,4,1,X'$HEX',0)" 2>&1
}
echo "=== A. permissions and signatures"
make 1 -
look none
open -n -g $W/Probe.app --args $W/live.txt 14; sleep 4
give kTCCServiceSystemPolicyAllFiles "$TCC" 2; give kTCCServiceSystemPolicyAppBundles "$TCC" 2
for f in Downloads Documents Desktop; do give kTCCServiceSystemPolicy${f}Folder "$HOME$TCC" 2; done
sleep 12; echo "-- live, given after 4 s"; cat $W/live.txt
look given
make 2 -; look rebuilt
echo "-- refused"; make 3 -; give kTCCServiceSystemPolicyAllFiles "$TCC" 0; give kTCCServiceSystemPolicyAppBundles "$TCC" 0; look refused
echo "=== B. an identity of this Mac"
export BRISA_KEYCHAIN=$W/test.keychain-db; security create-keychain -p x $BRISA_KEYCHAIN; security unlock-keychain -p x $BRISA_KEYCHAIN; security set-keychain-settings $BRISA_KEYCHAIN
security list-keychains -d user -s $BRISA_KEYCHAIN $(security list-keychains -d user | tr -d '"')
sh Tools/keep_permissions.sh; cat Signing.local.xcconfig
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k x $BRISA_KEYCHAIN > /dev/null 2>&1
security find-identity -p codesigning $BRISA_KEYCHAIN
make 4 "Brisa on this Mac"; give kTCCServiceSystemPolicyAllFiles "$TCC" 2; give kTCCServiceSystemPolicyAppBundles "$TCC" 2; look own
make 5 "Brisa on this Mac"; look own-rebuilt
echo "=== C. Xcode with it"
build() { xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration $1 -destination 'platform=macOS' -derivedDataPath DerivedData build 2>&1 | grep -E 'error|warning: .*sign|note: .*sign|Signing Identity|\*\* ' | sort | uniq -c | head -12; }
P=DerivedData/Build/Products
build Debug
if [ ! -d $P/Debug/Brisa.app ]; then
  echo "-- trusted"; security find-certificate -c "Brisa on this Mac" -p $BRISA_KEYCHAIN > $W/c.pem
  sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain $W/c.pem; security find-identity -v -p codesigning; build Debug
fi
state() { codesign -dvv -r- $1 2>&1 | grep -E 'flags|Authority|designated|TeamId'; ls $1/Contents/MacOS; $1/Contents/MacOS/Brisa & X=$!; sleep 12; kill -0 $X && echo "STAYS OPEN $1"; kill $X; codesign -v --verify --strict $1 && echo VALID; }
state $P/Debug/Brisa.app
build Release; state $P/Release/Brisa.app
log show --last 5m --predicate 'eventMessage CONTAINS "Library Validation" OR eventMessage CONTAINS "library load"' --style compact 2>/dev/null | tail -5 | cut -c1-300
