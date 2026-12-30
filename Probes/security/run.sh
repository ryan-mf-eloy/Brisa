if build; then
  export TEST_RUNNER_BRISA_CORPUS="/usr/bin:/usr/libexec:/Applications/Google Chrome.app:/Applications/Firefox.app:/Applications/Microsoft Edge.app:/opt/homebrew/Cellar"
  tests BrisaTests/SecurityTests/testToolsOfThisMachineAreClean BrisaTests/SecurityTests/testSecondScanReadsOnlyWhatChanged BrisaTests/ServiceTests BrisaUITests/SecurityFlowTests/testLiveProtectionShowsWhatArrived
  grep -E "^(Library|Live|Corpus|Memory)" out/tests.log | cut -c1-900 | head -120
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
