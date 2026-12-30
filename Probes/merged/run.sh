build && tests BrisaTests BrisaUITests/FindFlowTests BrisaUITests/CleanupFlowTests BrisaUITests/NavigationTests; R=$?
$PROJECT -configuration Release build 2>&1 | grep -E 'error:|warning:|\*\* ' | sort -u | head -20
return $R
