swift test --package-path BrisaCore --filter "SeekTests|CleanupTests|InventoryTests" 2>&1 | grep -E 'error:|failed|Executed|Search of' | sort -u | head -30
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests/FindTests BrisaTests/LibraryFlowTests BrisaTests/ServiceTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer BrisaUITests/CleanupFlowTests/testAnalysisCanBeFollowedAndCancelled BrisaUITests/NavigationTests
grep -E "Index |First results|Learned|Apps outside|Without the index" out/tests.log | cut -c1-200
