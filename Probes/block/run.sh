mkdir -p out/scripts; sw_vers -productVersion
build || { grep -E 'error' -A6 out/build.log | grep -v "^--" | head -80; return 1; }
sudo security authorizationdb write system.privilege.admin allow
export TEST_RUNNER_BRISA_REAL=1; tests BrisaTests/BlockTests; grep -E "BLOCK took|CHECK took" out/tests.log; ls /Library/PrivilegedHelperTools /etc/hosts*; unset TEST_RUNNER_BRISA_REAL
mv out/pictures out/p1; tests BrisaUITests/BlockFlowTests; mv out/p1/* out/pictures/
echo "=== times"; BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'testScriptsForTheSystem' 2>&1 | grep -E 'error|Executed' | tail -1
time sudo sh out/scripts/apply.sh; curl -m 9 -so /dev/null -w '1.1.1.1 443 %{time_total} %{errormsg}\n' https://1.1.1.1; curl -m 9 -so /dev/null -w '1.1.1.1 80 %{time_total} %{errormsg}\n' http://1.1.1.1; curl -m 9 -so /dev/null -w 'youtube %{time_total} %{errormsg}\n' https://www.youtube.com
time launchctl print system/org.brisa.blocker > /dev/null; time nettop -L 1 -n -x -J state > /dev/null; sudo pfctl -a com.apple/org.brisa.blocker -sr 2>/dev/null; time sudo sh out/scripts/remove.sh
