mkdir -p out/scripts; sw_vers -productVersion; uname -m; export CI=1
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'BlockPlanTests' 2>&1 | grep -E 'error|Executed|skipped' | tail -3
export BRISA_BROWSERS="${BROWSERS:-chrome edge firefox safari}"
SECONDS=0; python3 Tools/check_block.py "$PWD/out/scripts" | grep -vE "  ok   (was open|after|restarted|removed|before|reopened)"; echo "exit ${PIPESTATUS[0]} in $SECONDS s"
build || { grep -E 'error' -A6 out/build.log | grep -v "^--" | head -80; return 1; }
sudo security authorizationdb write system.privilege.admin allow 2>/dev/null
export TEST_RUNNER_BRISA_REAL=1; tests BrisaTests/BlockTests BrisaTests/ServiceTests/testBlockerBlocksAndUnblocksInOneStep BrisaUITests/BlockFlowTests; grep -E "BLOCK took|CHECK took" out/tests.log
networksetup -listlocations; ls /Library/PrivilegedHelperTools /etc/hosts*
