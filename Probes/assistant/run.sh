grep -rhoE '(systemName|systemImage|symbol|icon): "[^"]+"|"[a-z0-9]+(\.[a-z0-9]+)+"' Brisa --include='*.swift' \
  | sed -E 's/^[a-zA-Z]+: //; s/"//g' | grep -vE '^(brisa|hw|com|org)\.' | sort -u > out/symbols.txt
cat > out/symbols.swift <<'END'
import AppKit
var missing = [String]()
while let name = readLine() { if NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil { missing.append(name) } }
print(missing.isEmpty ? "All symbols exist" : "error: missing symbols: \(missing)")
END
swift out/symbols.swift < out/symbols.txt
build || exit 1
tests BrisaTests/TalkTests BrisaTests/ServiceTests BrisaTests/MacIntegrationTests BrisaUITests/AssistantFlowTests BrisaUITests/NavigationTests
$PROJECT -configuration Release build 2>&1 | grep -E 'error:|warning: .*Brisa/|\*\* '
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"top_processes","arguments":{"sort":"memory"}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"recent_alerts"}}' \
  '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"health"}}' \
  | DerivedData/Build/Products/Release/Brisa.app/Contents/MacOS/Brisa mcp > out/mcp.jsonl
python3 -c "
import json
lines=[json.loads(l) for l in open('out/mcp.jsonl')]
print([t['name'] for t in lines[1]['result']['tools']])
for l in lines[2:]: print(l['id'], l['result']['isError'], repr(l['result']['content'][0]['text'][:120]))"
