launchctl enable gui/$(id -u)/com.apple.notificationcenterui.agent; launchctl bootstrap gui/$(id -u) /System/Library/LaunchAgents/com.apple.notificationcenterui.plist; launchctl kickstart gui/$(id -u)/com.apple.notificationcenterui.agent; sleep 3; pgrep -lf -i notificationcenter
sw_vers -productVersion
build && tests BrisaTests/AlertTests BrisaUITests/AlertsFlowTests; grep -E "Alerts:|Links:|Alerts said" out/tests.log | sort -u
