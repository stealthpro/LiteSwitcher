#!/bin/sh
# Creates the local identity that LiteSwitcher releases are signed with.
#
# macOS ties an Accessibility grant to the app's code signature. An ad-hoc
# signature, which is what the build produces by default, is a hash of the
# code, so every update looks like a different app and the permission has to
# be granted again. A signature made with a certificate is tied to that
# certificate instead, so the same grant survives later updates.
#
#   ./tools/make-signing-identity.sh
#
# The identity is created in its own keychain, not in the login keychain:
# nothing else on the machine is touched, and no password prompt appears. The
# keychain password is generated here and kept next to it in
# ~/Library/Application Support/LiteSwitcher/signing-password (readable only
# by you). make-dmg.sh uses both to sign the app; without them it falls back to
# the ad-hoc signature, exactly as before.
#
# The certificate is self-signed on purpose: it only has to be stable, not
# trusted by Apple. It does not make the app notarized, so downloads are still
# blocked by Gatekeeper on another Mac, as they already are.
set -eu

NAME="LiteSwitcher Local Signing"
KEYCHAIN="$HOME/Library/Keychains/LiteSwitcher-Signing.keychain-db"
PASSWORD_FILE="$HOME/Library/Application Support/LiteSwitcher/signing-password"

if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"; then
    echo "Already set up: $NAME in $KEYCHAIN"
    exit 0
fi

mkdir -p "$(dirname "$PASSWORD_FILE")"
if [ -f "$PASSWORD_FILE" ]; then
    PASSWORD=$(cat "$PASSWORD_FILE")
else
    PASSWORD=$(openssl rand -hex 24)
    umask 077
    printf '%s' "$PASSWORD" > "$PASSWORD_FILE"
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/liteswitcher-identity.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

echo "Creating $NAME..."
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
    -subj "/CN=$NAME" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" 2>/dev/null

# OpenSSL 3 writes a PKCS#12 that the system importer refuses unless the older
# algorithms are requested, hence -legacy.
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout "pass:$PASSWORD" -name "$NAME"

security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign
# Lets codesign use the key without asking for the keychain password every build.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" > /dev/null

security find-identity -p codesigning "$KEYCHAIN" | grep "$NAME"
echo "Done. ./make-dmg.sh now signs LiteSwitcher with this identity."
