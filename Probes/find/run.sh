swift test --package-path BrisaCore 2>&1 | grep -E 'error:|failed|Executed|Search of' | sort -u | head -30
build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests/testReviewCleanAndUndo BrisaUITests/CleanupFlowTests/testChoosingInTheExplorer BrisaUITests/CleanupFlowTests/testMissingFoldersShowAnError BrisaUITests/CleanupFlowTests/testAnalysisCanBeFollowedAndCancelled BrisaUITests/CleanupFlowTests/testMenuBarPanelWithoutTheWindow BrisaUITests/CleanupFlowTests/testScreensWithRealMetrics BrisaUITests/NavigationTests
grep -E "Index |First results|Learned|Apps outside|Without the index" out/tests.log | cut -c1-200
sudo mdutil -i off / > /dev/null 2>&1; tests BrisaTests/FindTests/testWithoutTheIndexTheFoldersAnswer; grep "Without the index" out/tests.log
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release -destination platform=macOS -derivedDataPath DerivedData build 2>&1 | grep -E "error:|warning: .*(Seeker|FindView|Cleanup)|\*\* " | sort -u | head
