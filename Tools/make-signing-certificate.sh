#!/bin/bash
#
# Makes the certificate that build.sh and package.sh sign Incant with.
#
# Run it once:  ./Tools/make-signing-certificate.sh
#               (or double-click "Make Signing Certificate.command")
#
# Why: macOS remembers Microphone and Accessibility permission by who signed
# the app. A build with no certificate is "ad hoc" signed, which gives it a
# new identity every single time, so every rebuild has to be granted its
# permissions again. A certificate of your own gives every build the same
# identity and the permissions stay put.
#
# The certificate is self signed. It costs nothing, it never leaves this Mac,
# and it holds a name and nothing else: no email address, no Apple account.
# It does not make Gatekeeper trust the app on other people's Macs. Only a
# paid Apple Developer ID does that.
#
set -euo pipefail

NAME="${INCANT_SIGN_IDENTITY:-Incant Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# The system's own openssl on purpose. A newer one from Homebrew writes a
# file format the keychain cannot read.
OPENSSL="/usr/bin/openssl"

say()  { printf "\033[1;38;5;208m==>\033[0m %s\n" "$1"; }
die()  { printf "\033[1;31m[error]\033[0m %s\n" "$1"; exit 1; }

manual_steps() {
	cat <<STEPS

  You can make it by hand instead. It takes a minute:

    1. Open Keychain Access (in Applications > Utilities).
    2. In the menu bar choose Keychain Access > Certificate Assistant >
       Create a Certificate.
    3. Name:              $NAME
       Identity Type:     Self Signed Root
       Certificate Type:  Code Signing
    4. Tick "Let me override defaults", click Continue, and on the screen
       that asks for an Email Address, clear that field. Then keep clicking
       Continue and finally Create.

  Then run the build again.

STEPS
}

[ -x "$OPENSSL" ] || { manual_steps; die "No openssl at $OPENSSL."; }
command -v security >/dev/null 2>&1 || die "This script only runs on macOS."

EXISTING="$(security find-identity -p codesigning 2>/dev/null || true)"
case "$EXISTING" in
	*"\"$NAME\""*)
		say "A certificate called \"$NAME\" is already in your keychain. Nothing to do."
		exit 0
		;;
esac

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.conf" <<CONF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no

[ dn ]
CN = $NAME

[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF

say "Making the certificate \"$NAME\"..."
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
	-config "$WORK/cert.conf" \
	-keyout "$WORK/key.pem" -out "$WORK/cert.pem" >"$WORK/openssl.log" 2>&1 \
	|| { cat "$WORK/openssl.log"; manual_steps; die "openssl could not make the certificate."; }

# The password only protects the file for the few seconds it exists.
PASS="incant$RANDOM$RANDOM"
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
	-name "$NAME" -out "$WORK/cert.p12" -passout "pass:$PASS" >>"$WORK/openssl.log" 2>&1 \
	|| { cat "$WORK/openssl.log"; manual_steps; die "openssl could not bundle the certificate."; }

say "Adding it to your login keychain. macOS may ask for your password."
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null 2>"$WORK/import.log" \
	|| { cat "$WORK/import.log"; manual_steps; die "The keychain would not take the certificate."; }

AFTER="$(security find-identity -p codesigning 2>/dev/null || true)"
case "$AFTER" in
	*"\"$NAME\""*) ;;
	*) manual_steps; die "The certificate was added but macOS does not list it for code signing." ;;
esac

say "Done."
cat <<INFO

  "$NAME" is in your login keychain. From now on build.sh and package.sh
  sign with it by themselves.

  The first build after this: macOS asks whether codesign may use the key.
  Choose Always Allow. Then grant Incant Accessibility one last time, by
  removing it from the list in System Settings and adding it back. After that
  the permission stays across rebuilds.

  Keep this certificate. If it is deleted, the next build gets a new identity
  and everyone who installed your release has to grant permissions once more.

INFO
