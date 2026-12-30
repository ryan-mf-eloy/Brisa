if build; then
  # Items of the administrator: the same scripts the app runs with the password, here with sudo.
  mkdir -p "$RUNNER_TEMP/s"; BRISA_SCRIPTS="$RUNNER_TEMP/s" swift test --package-path BrisaCore --filter testScriptsOfTheAdministrator 2>&1 | grep -E "error|Executed" | tail -2
  L=/Library/LaunchDaemons/org.brisa.test.plist
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>org.brisa.test</string><key>ProgramArguments</key><array><string>/bin/sleep</string><string>600</string></array><key>RunAtLoad</key><true/></dict></plist>' | sudo tee $L >/dev/null
  sudo launchctl bootstrap system $L; sleep 1; pgrep -fl "sleep 600"
  sudo sh "$RUNNER_TEMP/s/take.sh"; echo "take $?"; ls -la $L 2>&1; ls -laR "$RUNNER_TEMP/s/quarantine"; sleep 1; pgrep -fl "sleep 600" || echo "the daemon ended"
  sudo sh "$RUNNER_TEMP/s/restore.sh"; echo "restore $?"; ls -la $L; sudo rm $L
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests BrisaUITests/SecurityFlowTests
  grep -E "^(Library|Audit|Live|Corpus|Rules|Read|Checked|Signature)" out/tests.log | cut -c1-400 | grep -v "^Audit.*fine$" | head -120
  python3 - <<'P'
import re
t=open('/private/var/protected/xprotect/XProtect.bundle/Contents/Resources/XProtect.yara',encoding='utf8',errors='replace').read()
m=re.search(r'left out \[(.*?)\]',open('out/tests.log').read())
names=re.findall(r'"(\w+)"',m.group(1)) if m else []
for r in re.split(r'(?m)^(?=(?:private |global )*rule )',t):
    n=re.match(r'(?:private |global )*rule\s+(\w+)',r)
    if n and n.group(1) in names: print('=====',r[:300],'\n ... \n',r[-900:])
P
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
