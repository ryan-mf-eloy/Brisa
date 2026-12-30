swift test --package-path BrisaCore --filter "SeekTests|CleanupTests|InventoryTests" 2>&1 | grep -E 'error:|failed|Executed|Search of' | sort -u | head -30
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
many() { # SECONDS NAME ITERATIONS
  $PROJECT -only-testing:$2 -test-iterations $3 test-without-building > out/many.log 2>&1 & local p=$!
  ( sleep $1; kill -9 $p 2>/dev/null ) & local g=$!; wait $p; kill $g 2>/dev/null
  grep -E "error: -|Test Case.*(failed)|First results|Learned" out/many.log | sort | uniq -c | cut -c1-240 | head -40; grep -c "passed (" out/many.log
}
many 420 BrisaTests/FindTests 5
many 540 BrisaUITests/FindFlowTests/testFindWithoutAScan 6
tests BrisaTests/LibraryFlowTests BrisaTests/ServiceTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer BrisaUITests/CleanupFlowTests/testAnalysisCanBeFollowedAndCancelled BrisaUITests/NavigationTests
