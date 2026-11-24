#!/bin/sh
# Creates the self-signed code-signing identity "CmdPocket Self-Signed" in your login keychain, so every
# build.sh build has the same signature and macOS keeps the Accessibility / Screen Recording grants.
# Run it once yourself; macOS will ask for your login password to trust the certificate. Idempotent.
set -eu

NAME="CmdPocket Self-Signed"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl  # system LibreSSL: its PKCS#12 output is what `security import` understands

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists and is trusted for code signing. Nothing to do."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Found the \"$NAME\" certificate but it is not trusted for code signing yet."
    echo "This will: mark it trusted for code signing in your login keychain (macOS asks for your password)."
    security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/cert.pem"
else
    echo "This will:"
    echo "  1. create a 10-year self-signed code-signing certificate + private key named \"$NAME\""
    echo "  2. import both into $KEYCHAIN (key usable by /usr/bin/codesign)"
    echo "  3. mark the certificate trusted for code signing (macOS asks for your password)"
    printf "Continue? [y/N] "
    read -r answer
    [ "$answer" = y ] || [ "$answer" = Y ] || exit 1

    cat > "$TMP/req.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF
    "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/req.cnf" \
        -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
    PASS=$("$OPENSSL" rand -hex 16)
    "$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
        -out "$TMP/id.p12" -passout "pass:$PASS"
    security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
fi

security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "Done: \"$NAME\" is ready. Run ./build.sh — the first codesign may ask to allow keychain access (choose Always Allow)."
else
    echo "The identity is not listed as valid yet; check Keychain Access › login › Certificates." >&2
    exit 1
fi
