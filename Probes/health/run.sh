build && tests BrisaTests/HealthTests BrisaTests/MacIntegrationTests BrisaUITests/HealthFlowTests BrisaUITests/NavigationTests BrisaUITests/CleanupFlowTests
r=$?
$PROJECT -configuration Release build 2>&1 | grep -E 'error:|\*\* ' | sort -u
return $r
