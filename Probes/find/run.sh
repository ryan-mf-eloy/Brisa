swift test --package-path BrisaCore --filter "SeekTests|CleanupTests|InventoryTests" 2>&1 | grep -E 'error:|failed|Executed|Search of' | sort -u | head -30
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests/FindTests BrisaTests/LibraryFlowTests BrisaTests/ServiceTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer BrisaUITests/CleanupFlowTests/testAnalysisCanBeFollowedAndCancelled BrisaUITests/NavigationTests
grep -E "First results|Learned" out/tests.log | cut -c1-200; cp out/tests.log out/tests-all.log
$PROJECT -only-testing:BrisaUITests/FindFlowTests/testFindWithoutAScan -test-iterations 6 -resultBundlePath out/many.xcresult test-without-building > out/many.log 2>&1
grep -E "error: -|Test Case.*(passed|failed)" out/many.log | cut -c1-250; rm -rf out/many.xcresult
