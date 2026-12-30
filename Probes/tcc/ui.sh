. Probes/lib.sh
build || { grep -B2 -A6 "error:" out/build.log | head -80; exit 0; }
tests BrisaUITests/NavigationTests BrisaTests/TalkTests
grep -n "XCTFail\|TheWayOfTheAssistants" -A3 out/tests.log | head -20 | cut -c1-1800
