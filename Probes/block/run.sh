mkdir -p out/scripts; sw_vers -productVersion; uname -m
BRISA_SCRIPTS="$PWD/out/scripts" swift test --package-path BrisaCore --filter 'BlockPlanTests' 2>&1 | grep -E 'error|Executed|skipped' | tail -4
export BRISA_BROWSERS="firefox"; SECONDS=0; python3 Tools/check_block.py "$PWD/out/scripts"; echo "exit $? in $SECONDS s"
