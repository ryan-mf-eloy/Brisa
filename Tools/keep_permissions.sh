#!/bin/sh
# Keeps the permissions of Brisa from one build to the next.
#
#     Tools/keep_permissions.sh           once on each Mac
#     Tools/keep_permissions.sh --undo    takes everything back
#
# macOS ties each permission to the signature of the app. Built without an identity, Brisa has a new signature each time:
# the permission stays in the list, turned on, for a build that is gone. This makes an identity only for this Mac, a
# certificate in your login keychain. It is not a developer account, it signs nothing else and nothing leaves the Mac.
set -eu
NAME="Brisa on this Mac"
cd "$(dirname "$0")/.."
SETTINGS=Signing.local.xcconfig
KEYCHAIN="${BRISA_KEYCHAIN:-$(security login-keychain | sed 's/^ *"//; s/"$//')}"

if [ "${1:-}" = --undo ]; then
    rm -f "$SETTINGS"
    while security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; do security delete-identity -c "$NAME" "$KEYCHAIN" > /dev/null; done
    echo "The identity is gone. The next build is signed as before."
    exit 0
fi

if ! security find-certificate -c "$NAME" "$KEYCHAIN" > /dev/null 2>&1; then
    umask 077
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
    cat > "$WORK/request" <<END
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $NAME
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
END
    SECRET=$(/usr/bin/openssl rand -hex 24)
    /usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes -config "$WORK/request" -keyout "$WORK/key" -out "$WORK/certificate" 2> /dev/null
    /usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$WORK/key" -in "$WORK/certificate" -out "$WORK/identity.p12" -passout "pass:$SECRET"
    # Only codesign may use the key, and nobody can copy it out of the keychain.
    security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$SECRET" -x -T /usr/bin/codesign > /dev/null
fi

cat > "$SETTINGS" <<END
// Written by Tools/keep_permissions.sh, only for this Mac.
CODE_SIGN_IDENTITY = $NAME
// Signed for real, the app only opens with parts of the same team, and this identity has none. So it stays in one part.
ENABLE_DEBUG_DYLIB = NO
END
echo "Done. Build Brisa again and give the permissions one last time."
echo "If macOS asks whether codesign may use the key, type your password and choose Always Allow."
