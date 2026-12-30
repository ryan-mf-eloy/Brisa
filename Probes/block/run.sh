mkdir -p out/scripts; sw_vers -productVersion
build || { grep -E 'error' -A6 out/build.log | grep -v "^--" | head -80; return 1; }
tests BrisaTests/BlockTests BrisaTests/ServiceTests/testBlockerBlocksAndUnblocksInOneStep BrisaUITests/BlockFlowTests
echo "=== the real block"
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'testScriptsForTheSystem' 2>&1 | grep -E 'error|Executed' | tail -1
sudo sh out/scripts/apply.sh; export TEST_RUNNER_BRISA_BLOCKED=1; tests BrisaTests/BlockTests/testTheRealTestSeesTheRealBlock; sudo sh out/scripts/remove.sh; ls /Library/PrivilegedHelperTools /etc/hosts*
