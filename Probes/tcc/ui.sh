. Probes/lib.sh
build || { grep -B2 -A6 "error:" out/build.log | head -80; exit 0; }
tests BrisaUITests/NavigationTests BrisaUITests/AssistantFlowTests BrisaTests/TalkTests BrisaTests/ServiceTests
