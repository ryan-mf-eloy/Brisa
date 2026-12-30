build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
many() { # SECONDS NAME ITERATIONS
  $PROJECT -only-testing:$2 -test-iterations $3 test-without-building > out/many-$3.log 2>&1 & local p=$!
  ( sleep $1; kill -9 $p 2>/dev/null ) & local g=$!; wait $p; kill $g 2>/dev/null
  grep -E "error: -|Test Case.*(failed)|First results|Learned" out/many-$3.log | sort | uniq -c | cut -c1-240 | head -40; grep -c "passed (" out/many-$3.log
}
many 420 BrisaTests/FindTests 6
many 480 BrisaUITests/FindFlowTests/testFindWithoutAScan 7
tests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer
