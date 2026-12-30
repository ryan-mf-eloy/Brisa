build && tests BrisaTests BrisaUITests/AlertsFlowTests BrisaUITests/NavigationTests BrisaUITests/BlockFlowTests; R=$?
$PROJECT -configuration Release build 2>&1 | grep -E 'error:|warning:|\*\* ' | sort -u | head -20
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"security"}}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"recent_alerts"}}' '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"network"}}' | DerivedData/Build/Products/Release/Brisa.app/Contents/MacOS/Brisa mcp | cut -c1-700
return $R
