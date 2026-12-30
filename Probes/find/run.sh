build || { grep -E "error:" -A3 out/build.log | head -60; exit 0; }
echo "ON"; tests BrisaTests/FindTests BrisaUITests/FindFlowTests
sudo mdutil -i off / > /dev/null 2>&1; mdutil -s /
echo "OFF"; tests BrisaTests/FindTests; grep "Without the index" out/tests.log
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Release -destination platform=macOS -derivedDataPath DerivedData build 2>&1 | grep -E "error:|warning: .*(Seeker|FindView|Cleanup|Sendable)|\*\* " | sort -u | head
