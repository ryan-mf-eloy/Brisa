build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
tests BrisaTests/FindTests BrisaTests/LibraryFlowTests BrisaUITests/FindFlowTests
grep -E "Index |First results|Learned|Apps outside|Without the index" out/tests.log | cut -c1-260
ls -dlO ~/Library/Containers/*/.com.apple* 2>/dev/null | head -3; ls ~/Library/Containers | grep -v com.apple | head
sudo mdutil -i off / > /dev/null; tests BrisaTests/FindTests/testWithoutTheIndexTheFoldersAnswer; grep "Without the index" out/tests.log
