mkdir -p out/scripts; sw_vers -productVersion; uname -m; export CI=1
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'BlockPlanTests' 2>&1 | grep -E 'error|Executed|skipped' | tail -5
SECONDS=0; python3 Tools/check_block.py "$PWD/out/scripts" locations; echo "exit $? in $SECONDS s"
networksetup -listlocations; networksetup -listallnetworkservices; ls /Library/PrivilegedHelperTools /etc/hosts*
