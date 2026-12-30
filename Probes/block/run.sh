mkdir -p out; sw_vers -productVersion; uname -m; export RUNNER_TEMP="$PWD/out/temp"; mkdir -p "$RUNNER_TEMP"
cat > out/one.sh <<'STEP'
# The same script the app runs with the password of the administrator, here with sudo, and then undone.
BRISA_SCRIPTS="$RUNNER_TEMP" swift test --package-path BrisaCore --filter testScriptsForTheSystem
set -x
reach() { curl -m 8 -so /dev/null "$1" && echo open || echo closed; }
cp /etc/hosts "$RUNNER_TEMP/hosts"
# A machine that has just started may still be without a network.
for i in 1 2 3 4 5 6; do BEFORE="$(reach https://www.youtube.com)$(reach https://1.1.1.1)"; [ "$BEFORE" = openopen ] && break; sleep 5; done
[ "$BEFORE" = openopen ]
sudo sh "$RUNNER_TEMP/apply.sh"
[ "$(reach https://www.youtube.com)$(reach https://1.1.1.1)$(reach https://www.apple.com)" = closedclosedopen ]
plutil -lint /Library/LaunchDaemons/org.brisa.blocker.plist
# As after a restart: the firewall is empty and only the saved item loads the list again.
sudo launchctl bootout system/org.brisa.blocker
sudo pfctl -q -a com.apple/org.brisa.blocker -F rules
[ "$(reach https://1.1.1.1)" = open ]
sudo launchctl bootstrap system /Library/LaunchDaemons/org.brisa.blocker.plist; sleep 4
[ "$(reach https://1.1.1.1)" = closed ]
sudo sh "$RUNNER_TEMP/remove.sh"
[ "$(reach https://www.youtube.com)$(reach https://1.1.1.1)" = openopen ]
diff /etc/hosts "$RUNNER_TEMP/hosts" && echo "Everything as it was"
set +x
# The site, its subdomains and its other domains in real browsers: open before, opened after, with secure DNS,
# after a restart, taken out, a list of the first version and one that ends by itself.
python3 Tools/check_block.py "$RUNNER_TEMP"
STEP
cat > out/two.sh <<'STEP'
set -o pipefail
check() {
  xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' -derivedDataPath DerivedData \
    "-only-testing:BrisaTests/BlockTests/$1" test-without-building | grep --line-buffered -E 'error:|Test Case|took|\*\* '
}
# First the app looks at a block made by the script. Then it makes one with Safari open, and undoes it. For this the
# administrator of this machine says yes without a window, only for a moment.
sudo sh "$RUNNER_TEMP/apply.sh"
TEST_RUNNER_BRISA_BLOCKED=1 check testTheRealTestSeesTheRealBlock && SEEN=0 || SEEN=1
sudo sh "$RUNNER_TEMP/remove.sh"
security authorizationdb read system.privilege.admin > "$RUNNER_TEMP/right.plist"
sudo security authorizationdb write system.privilege.admin allow
TEST_RUNNER_BRISA_REAL=1 check testTheWholeWayWithSafariOpen && WHOLE=0 || WHOLE=1
sudo security authorizationdb write system.privilege.admin < "$RUNNER_TEMP/right.plist"
[ $SEEN$WHOLE = 00 ]
STEP
cat > out/neighbors.py <<'STEP'
import sys, time; sys.path.insert(0, "Tools"); import check_block as c
b = c.Browser("safari"); print(b.visit("https://www.google.com/")); first = b.ask("GET", "/window")
new = b.ask("POST", "/window/new", {"type": "tab"})["handle"]; b.ask("POST", "/window", {"handle": new}); print(b.visit(c.SITE)); time.sleep(3)
b.ask("POST", "/window", {"handle": first}); print("google before", b.fetch())
print(c.run("sudo sh out/temp/apply.sh")); print("rules", c.run("sudo pfctl -a com.apple/org.brisa.blocker.open -sr 2>/dev/null | wc -l"))
for i in range(5):
    t = time.time(); print("google after", b.fetch(), round(time.time() - t, 1))
b.ask("POST", "/window", {"handle": new})
for i in range(3):
    t = time.time(); print("youtube after", b.fetch(), round(time.time() - t, 1))
b.close(); print(c.run("sudo sh out/temp/remove.sh"))
STEP
export BRISA_BROWSERS="firefox safari"
echo "=== step one"; SECONDS=0; bash -e out/one.sh 2>&1 | grep -v -E "  ok  |Compiling|^\\+|Test S"; echo "status ${PIPESTATUS[0]} in $SECONDS s"
echo "=== neighbors"; python3 out/neighbors.py
build || { grep -E 'error' -A6 out/build.log | grep -v "^--" | head -80; return 1; }
echo "=== step two"; SECONDS=0; bash -e out/two.sh | grep -v IDETest; echo "status ${PIPESTATUS[0]} in $SECONDS s"
tests BrisaTests/BlockTests BrisaTests/ServiceTests BrisaTests/MacIntegrationTests BrisaUITests/BlockFlowTests BrisaUITests/NavigationTests BrisaUITests/AssistantFlowTests
ls /Library/PrivilegedHelperTools /etc/hosts*
