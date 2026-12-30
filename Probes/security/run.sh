if build; then
  mkdir -p "$RUNNER_TEMP/s"; export BRISA_SCRIPTS="$RUNNER_TEMP/s"
  core() { swift test --package-path BrisaCore --filter "$1" 2>&1 | grep -E "error:|Kept:|Executed" | tail -${2:-2}; }
  L=/Library/LaunchDaemons/org.brisa.test.plist
  plant() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>org.brisa.test</string><key>ProgramArguments</key><array><string>/bin/sleep</string><string>600</string></array><key>RunAtLoad</key><true/></dict></plist>' | sudo tee $L >/dev/null; sudo launchctl bootstrap system $L; sleep 1; pgrep -fl "sleep 600"; }
  plant; core testScriptsForTheRealFolders
  echo "wrong user: $(sh "$BRISA_SCRIPTS/take.sh" 2>&1) $?"
  sudo sh "$BRISA_SCRIPTS/take.sh"; echo "take $?"; ls -la $L 2>&1; ls -laR "/Library/Application Support/Brisa"; sleep 1; pgrep -fl "sleep 600" || echo "the daemon ended"
  BRISA_KEPT=closed core testScriptsForTheRealFolders 3
  sudo sh "$BRISA_SCRIPTS/restore.sh"; echo "restore $?"; ls -la $L; sudo rm $L; ls -la "/Library/Application Support/Brisa/Quarantine"
  plant; unset BRISA_KEPT; core testScriptsForTheRealFolders; sudo sh "$BRISA_SCRIPTS/take.sh"; sudo sh "$BRISA_SCRIPTS/release.sh"; echo "release $?"; sudo ls -laR "/Library/Application Support/Brisa/Quarantine"
  BRISA_KEPT=leaving core testScriptsForTheRealFolders 3; sudo rm -rf "/Library/Application Support/Brisa"
  unset BRISA_SCRIPTS
  echo "as the administrator"; sudo swift test --package-path BrisaCore --scratch-path /tmp/rootbuild --filter "ProtectionTests" 2>&1 | grep -E "error:|Limits|Executed" | sort -u | tail -12; sudo rm -rf /tmp/rootbuild
  mkdir -p ~/.sync; osacompile -s -o ~/.sync/Sync.app -e 'on run' -e 'end run'; open -g ~/.sync/Sync.app; sleep 2
  export TEST_RUNNER_BRISA_OPEN_APP=$HOME/.sync/Sync.app
  tests BrisaTests/SecurityTests BrisaTests/ServiceTests BrisaUITests/SecurityFlowTests; pgrep -fl Sync.app || echo "Sync quit"
  grep -E "^(Library|Audit|Live|Limits|Checked|Memory)" out/tests.log | grep -v "fine$" | cut -c1-400
  swift test --package-path BrisaCore 2>&1 | grep -E "error:|Limits|Executed" | tail -5
else grep -E "error" -A3 out/build.log | grep -v "Intermediates\|clang" | head -60; fi
