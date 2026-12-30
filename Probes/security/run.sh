if build; then
  export TEST_RUNNER_BRISA_CORPUS="/usr/bin:/Applications/Google Chrome.app:/Applications/Firefox.app:/Applications/Xcode_16.4.app/Contents/Developer/usr:/Applications:/Library"
  case "$(uname -m)" in x86_64) unset TEST_RUNNER_BRISA_CORPUS; ALSO="BrisaTests/ServiceTests BrisaTests/MacIntegrationTests BrisaUITests/NavigationTests";; *) TEST_RUNNER_BRISA_CORPUS="/usr/bin:/usr/libexec:/Applications/Google Chrome.app:/Applications/Firefox.app:/Applications/Microsoft Edge.app:/opt/homebrew:/Library/Developer/CommandLineTools";; esac
  tests BrisaTests/SecurityTests BrisaUITests/SecurityFlowTests $ALSO
  grep -E "^(Library|Live|Corpus|Memory|Registered)" out/tests.log | cut -c1-900 | head -120
  grep -rhoE '(systemName|systemImage|symbol|icon): "[^"]+"|"[a-z0-9]+(\.[a-z0-9]+)+"' Brisa --include='*.swift' | sed -E 's/^[a-zA-Z]+: //; s/"//g' | grep -vE '^(brisa|hw|com|org)\.' | sort -u > /tmp/symbols.txt
  printf 'import AppKit\nwhile let name = readLine() { if NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil { print("missing symbol:", name) } }\nprint("symbols checked")\n' > /tmp/symbols.swift
  swift /tmp/symbols.swift < /tmp/symbols.txt
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
swift test --package-path BrisaCore 2>&1 | grep -E "error:|Executed" | tail -3
