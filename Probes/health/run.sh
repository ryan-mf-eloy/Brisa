sw_vers
mkdir -p out/panes
for p in Battery Time-Machine; do open "x-apple.systempreferences:com.apple.$p-Settings.extension"; sleep 8; screencapture -x out/panes/$p.png; done
osascript -e 'tell application "System Settings" to quit'; sleep 2
printf '%s\n' heart powerplug calendar bolt.fill battery.50 battery.100 eye.fill thermometer.medium testtube.2 externaldrive internaldrive exclamationmark.triangle.fill checkmark.circle.fill info.circle > $TMPDIR/s.txt
cat > $TMPDIR/s.swift <<'S'
import AppKit
while let n = readLine() { print(n, NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil) }
S
swift $TMPDIR/s.swift < $TMPDIR/s.txt | grep -v true; echo "symbols checked"
build && tests BrisaTests/HealthTests BrisaUITests/HealthFlowTests BrisaUITests/NavigationTests BrisaTests/MacIntegrationTests BrisaTests/ServiceTests
r=$?
grep "Health read" out/tests.log
return $r
