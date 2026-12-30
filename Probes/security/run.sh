python3 -m venv /tmp/venv && /tmp/venv/bin/pip -q install yara-python 2>&1 | tail -2
/tmp/venv/bin/python Tools/compare_yara.py /tmp/yara
BRISA_YARA=/tmp/yara swift test --package-path BrisaCore --filter testSameAnswersAsYara 2>&1 | grep -E "error|Yara:|Executed" | cut -c1-400 | head -30
export BRISA_CORPUS=/usr/local:$HOME/hostedtoolcache:/etc
if build; then
  export TEST_RUNNER_BRISA_CORPUS="/usr/bin:/usr/libexec:/usr/local:$HOME/hostedtoolcache:/Applications/Google Chrome.app:/Applications/Microsoft Edge.app:/Applications/Firefox.app:/Applications/Xcode_16.4.app/Contents/Developer/usr:$HOME/Library/Android/sdk/platform-tools:$HOME/.rustup:$HOME/.dotnet:/Library/Frameworks/Python.framework:/usr/sbin"
  tests BrisaTests/SecurityTests/testToolsOfThisMachineAreClean BrisaTests/SecurityTests/testEverythingAppleKeepsIsUsed BrisaTests/SecurityTests/testArchivesInsideArchivesHaveALimit BrisaUITests/SecurityFlowTests
  grep -E "^(Library|Audit|Live|Corpus|Memory)" out/tests.log | cut -c1-500 | head -120
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
