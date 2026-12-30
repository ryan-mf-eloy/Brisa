build || { grep -E "error" -A3 out/build.log | head -60; exit 0; }
tests BrisaTests/FindTests BrisaTests/LibraryFlowTests BrisaUITests/FindFlowTests
grep -E "Index |First results|Learned|Apps outside" out/tests.log | cut -c1-260
