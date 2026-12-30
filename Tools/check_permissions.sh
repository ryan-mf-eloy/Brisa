#!/bin/bash
# Proves on a disposable Mac what macOS answers about the permissions of Brisa, and that the identity made by
# `keep_permissions.sh` keeps them from one build to the next. It changes the register of permissions with sudo.
#
#     Tools/check_permissions.sh PATH/Brisa.app
set -euo pipefail
[ -n "${CI:-}" ] || { echo "Only for a disposable test machine."; exit 1; }
WORK=$(mktemp -d); APP="$WORK/Brisa.app"; DISK=kTCCServiceSystemPolicyAllFiles
REGISTER="/Library/Application Support/com.apple.TCC/TCC.db"
cp -R "$1" "$APP"
# As a new build does: something inside changes, and the app is signed again.
build() { echo "$RANDOM" > "$APP/Contents/Resources/build.txt"; codesign -f -o runtime -s "$1" --entitlements Brisa/Brisa.entitlements "$APP" 2> /dev/null; codesign -d -r- "$APP" 2> /dev/null | sed -n 's/^.*designated => //p'; }
# Opened as the person opens it, so that the answer is about Brisa and not about this script.
ask() { rm -f "$WORK/out"; open -n -W --stdout "$WORK/out" "$APP" --args permissions 2> /dev/null || true; for _ in $(seq 40); do [ -s "$WORK/out" ] && break; sleep 0.25; done; sleep 0.3; awk -v name="$1" '$1 == name { print $2 }' "$WORK/out"; }
# What System Settings writes when the person puts the app in the list.
give() {
    csreq -r- -b "$WORK/rule" <<< "$1"
    sudo sqlite3 "$REGISTER" "INSERT OR REPLACE INTO access(service,client,client_type,auth_value,auth_reason,auth_version,csreq,flags) VALUES('$DISK','org.brisa.Brisa',0,2,4,1,X'$(xxd -p "$WORK/rule" | tr -d '\n')',0)"
}
take() { sudo sqlite3 "$REGISTER" "DELETE FROM access WHERE service='$DISK' AND client='org.brisa.Brisa'"; }
expect() { if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: macOS answered “$2”"; BAD=1; fi; }
BAD=0

echo "== Without an identity"
take; RULE=$(build -); echo "  $RULE"
[ "$(ask $DISK)" != 0 ] || { echo "  FAIL it was never given"; BAD=1; }
give "$RULE"; expect "given, and it counts" "$(ask $DISK)" 0
build - > /dev/null; [ "$(ask $DISK)" != 0 ] && echo "  ok   the next build does not have it" || { echo "  FAIL the next build has it"; BAD=1; }

echo "== With an identity of this Mac"
export BRISA_KEYCHAIN="$WORK/test.keychain-db"
security create-keychain -p test "$BRISA_KEYCHAIN"; security unlock-keychain -p test "$BRISA_KEYCHAIN"
security list-keychains -d user -s "$BRISA_KEYCHAIN" $(security list-keychains -d user | tr -d '"')
Tools/keep_permissions.sh > /dev/null
Tools/keep_permissions.sh > /dev/null # Again, it changes nothing.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k test "$BRISA_KEYCHAIN" > /dev/null 2>&1
NAME=$(sed -n 's/^CODE_SIGN_IDENTITY = //p' Signing.local.xcconfig)
xcodebuild -project Brisa.xcodeproj -scheme Brisa -showBuildSettings 2> /dev/null | grep -q " CODE_SIGN_IDENTITY = $NAME" && echo "  ok   Xcode takes it" || { echo "  FAIL Xcode does not take it"; BAD=1; }
take; RULE=$(build "$NAME"); echo "  $RULE"; give "$RULE"
expect "given, and it counts" "$(ask $DISK)" 0
NEXT=$(build "$NAME"); expect "the next build has the same signature" "$NEXT" "$RULE"
expect "the next build has it too" "$(ask $DISK)" 0
Tools/keep_permissions.sh --undo > /dev/null
[ ! -e Signing.local.xcconfig ] && ! security find-certificate -c "$NAME" "$BRISA_KEYCHAIN" > /dev/null 2>&1 && echo "  ok   taken back" || { echo "  FAIL something was left"; BAD=1; }
take; security delete-keychain "$BRISA_KEYCHAIN"; rm -rf "$WORK"
exit $BAD
