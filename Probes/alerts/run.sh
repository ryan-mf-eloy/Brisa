echo "--- notification center"; pgrep -lf -i notificationcenter; launchctl list | grep -i -E "notif|usernoted|donot"; launchctl print-disabled gui/$(id -u) | grep -i notif
launchctl enable gui/$(id -u)/com.apple.notificationcenterui.agent; launchctl enable gui/$(id -u)/com.apple.notificationcenterui
ls /System/Library/LaunchAgents | grep -i notif; launchctl bootstrap gui/$(id -u) /System/Library/LaunchAgents/com.apple.notificationcenterui.plist; launchctl kickstart gui/$(id -u)/com.apple.notificationcenterui.agent; sleep 3; pgrep -lf -i notificationcenter
build && tests BrisaTests/AlertTests BrisaUITests/AlertsFlowTests; grep -E "Alerts:|Links:|Alerts said" out/tests.log | sort -u
