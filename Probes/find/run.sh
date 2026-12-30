build || { grep -E "error:" -A3 out/build.log | grep -v ScanDep | head -60; exit 0; }
$PROJECT -only-testing:BrisaTests/FindTests -test-iterations 4 test-without-building > out/many.log 2>&1 & P=$!
( sleep 600; kill -9 $P 2>/dev/null; pkill -9 -f xctest ) & wait $P
grep -E "error: -|Test Case.*(passed|failed|skipped)|First results|Learned" out/many.log | cut -c1-220
grep "Index " out/many.log | head -20 | cut -c1-120
tail -5 out/many.log | cut -c1-200
tests BrisaUITests/FindFlowTests
