#!/bin/bash
#
# Incant DMG packager.
#
# Builds a release, universal where the toolchain allows it, assembles a clean
# Incant.app carrying nothing personal, and wraps it in a drag to install
# disk image ready to hand to someone else.
#
# Run:  ./package.sh          (or double-click "Package Incant DMG.command")
#
# The difference from build.sh: build.sh makes the app you use yourself, and
# stamps this project folder into it so the debug log lands somewhere handy.
# That path contains your name and your email address, so the DMG build skips
# it and logs to the recipient's own Application Support folder instead.
#
# It also compiles with debug info off. Swift otherwise writes the full source
# path of every file into the binary's symbol table, and a project that lives
# in a cloud synced folder can carry an account name or email address in that
# path. A release build is not automatically free of your name.
#
set -euo pipefail

cd "$(dirname "$0")"
PROJECT_DIR="$(pwd)"

APP_NAME="Incant"
VOL_NAME="Incant"
SCRATCH="$HOME/Library/Caches/IncantPackage"
BUILD_DIR="$SCRATCH/build"
STAGE="$SCRATCH/stage"
APP_BUNDLE="$STAGE/$APP_NAME.app"

say()  { printf "\033[1;38;5;208m==>\033[0m %s\n" "$1"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$1"; }
die()  { printf "\033[1;31m[error]\033[0m %s\n" "$1"; exit 1; }

# ------------------------------------------------------------------ checks
command -v swift   >/dev/null 2>&1 || die "Swift not found. Run:  xcode-select --install"
command -v hdiutil >/dev/null 2>&1 || die "hdiutil not found. This script only runs on macOS."
OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$OS_MAJOR" -ge 26 ] || die "Incant needs macOS 26 to build and to run."
[ -f "$PROJECT_DIR/INSTALL.txt" ] || die "INSTALL.txt is missing. It goes in the DMG as the read me, so the build stops rather than shipping without it."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist 2>/dev/null || echo 1.0.0)"
DMG_PATH="$PROJECT_DIR/Incant-$VERSION.dmg"

say "Packaging Incant $VERSION"
say "Using $(swift --version 2>&1 | head -n1)"

DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || echo unknown)"
case "$DEVELOPER_DIR" in
	*CommandLineTools*)
		warn "Only the Command Line Tools are selected, not full Xcode."
		warn "The universal build may not be available, in which case this falls back to one architecture."
		;;
esac

# Start from nothing. A stale scratch folder is how a package ends up shipping
# a binary from a previous version, or a single thin slice from a run that
# fell back.
rm -rf "$SCRATCH"
mkdir -p "$STAGE" "$BUILD_DIR"

# ----------------------------------------------------------------- compile
# -gnone keeps the source paths out of the symbol table. See the note up top.
SWIFT_FLAGS=(-c release --scratch-path "$BUILD_DIR" -Xswiftc -gnone)

# INCANT_NATIVE_ONLY=1 skips the universal attempt and builds for this machine's
# chip alone. The automatic builds on GitHub use it: it halves the build, and
# both of Incant's engines need Apple silicon anyway.
if [ "${INCANT_NATIVE_ONLY:-0}" = "1" ]; then
	say "Compiling release for this Mac's chip only, debug info off."
	swift build "${SWIFT_FLAGS[@]}" >"$SCRATCH/build.log" 2>&1 \
		|| { tail -80 "$SCRATCH/build.log"; die "Build failed. Full log: $SCRATCH/build.log"; }
	BIN_PATH="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path 2>/dev/null || echo "")"
else
	say "Compiling release, universal, debug info off. First run takes a few minutes."

	if swift build "${SWIFT_FLAGS[@]}" --arch arm64 --arch x86_64 >"$SCRATCH/build.log" 2>&1; then
		BIN_PATH="$(swift build "${SWIFT_FLAGS[@]}" --arch arm64 --arch x86_64 --show-bin-path 2>/dev/null || echo "")"
	else
		warn "Universal build failed, falling back to this Mac's architecture only."
		warn "Anyone on the other chip will not be able to run it. Log: $SCRATCH/build.log"
		swift build "${SWIFT_FLAGS[@]}" >>"$SCRATCH/build.log" 2>&1 \
			|| { tail -80 "$SCRATCH/build.log"; die "Build failed. Full log: $SCRATCH/build.log"; }
		BIN_PATH="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path 2>/dev/null || echo "")"
	fi
fi

# --show-bin-path does not always agree with where a universal build lands, so
# go looking rather than failing on a guess. The `|| true` matters: head closes
# the pipe, find dies of SIGPIPE, and pipefail would otherwise abort the whole
# script here with no message at all.
if [ -z "$BIN_PATH" ] || [ ! -f "$BIN_PATH/$APP_NAME" ]; then
	FOUND="$(find "$BUILD_DIR" -type f -name "$APP_NAME" -perm -111 -print 2>/dev/null | head -n1 || true)"
	[ -n "$FOUND" ] || die "Build finished but no $APP_NAME binary anywhere under $BUILD_DIR"
	BIN_PATH="$(dirname "$FOUND")"
fi

BINARY="$BIN_PATH/$APP_NAME"
say "Built: $BINARY"

# -E, because BSD grep on macOS does not read \| as alternation and this check
# would quietly report every universal build as thin.
ARCHS="$(lipo -archs "$BINARY" 2>/dev/null || echo unknown)"
if printf '%s' "$ARCHS" | grep -q arm64 && printf '%s' "$ARCHS" | grep -q x86_64; then
	ARCH_NOTE="universal, Apple Silicon and Intel"
else
	ARCH_NOTE="$ARCHS only"
	warn "Not universal. This DMG will only run on $ARCHS Macs."
fi

# ------------------------------------------------------------------- icon
# Pre-rendered from Icon/incant-icon-ember.svg, so packaging needs no SVG
# renderer and the shipped icon cannot drift from the artwork.
say "Building the app icon..."
ICNS="$SCRATCH/AppIcon.icns"
ICON_OK=1
if [ -d "$PROJECT_DIR/Resources/AppIcon.iconset" ]; then
	iconutil -c icns "$PROJECT_DIR/Resources/AppIcon.iconset" -o "$ICNS" 2>"$SCRATCH/icon.log" || ICON_OK=0
else
	ICON_OK=0
fi
[ "$ICON_OK" = "1" ] || warn "Icon build failed, the app gets the generic one. Log: $SCRATCH/icon.log"

# ----------------------------------------------------------------- bundle
say "Assembling $APP_NAME.app..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BINARY" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"
[ "$ICON_OK" = "1" ] && cp "$ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Incant's own start, stop, cancel and error sounds. If they are missing the
# app falls back to the system sounds, so this is a warning and not a stop.
cp "$PROJECT_DIR"/Resources/Sounds/*.wav "$APP_BUNDLE/Contents/Resources/" 2>/dev/null \
	|| warn "Sounds not copied. The app will use the system sounds instead."

# Deliberately NOT stamping IncantLogDirectory. That key carries this Mac's
# project path. Without it the app logs to the recipient's own Application
# Support folder, which is where it belongs on someone else's machine.

# Strip before signing, never after, or the signature no longer matches.
strip -S -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>>"$SCRATCH/strip.log" || \
	warn "strip declined. Not fatal, the check below is what actually decides."
xattr -cr "$APP_BUNDLE" 2>/dev/null || true

# ------------------------------------------------------- personal data check
# grep -a straight at the file, not `strings`. The paths Swift embeds live in
# the symbol table in __LINKEDIT, which is not a section, so macOS `strings`
# can walk right past them and report a binary clean while your email address
# is sitting in it. Reading the file whole also covers both slices at once.
say "Checking the bundle for anything personal..."

LEAKS=0
scan() {
	local pattern="$1" label="$2" file hit
	for file in "$APP_BUNDLE/Contents/MacOS/$APP_NAME" "$APP_BUNDLE/Contents/Info.plist" "$PROJECT_DIR/INSTALL.txt"; do
		[ -f "$file" ] || continue
		hit="$(grep -a -o -E -m1 "$pattern" "$file" 2>/dev/null || true)"
		if [ -n "$hit" ]; then
			warn "$label in $(basename "$file"):  $hit"
			LEAKS=1
		fi
	done
}

scan 'sk-[A-Za-z0-9]{20,}'                              "An API key"
scan 'AIza[A-Za-z0-9_-]{30,}'                           "A Google API key"
scan '/Users/[a-zA-Z0-9._-]+/'                          "A home directory path"
scan '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}'   "An email address"

if [ "$LEAKS" = "1" ]; then
	cat <<'HELP'

  Refusing to package, because the DMG would carry the strings listed above.

  If they look like source file paths or an email address you never typed into
  the code, they are compiler generated. Swift writes the absolute path of every
  source file into the symbol table, and this project lives in a folder whose
  name contains an email address.

  This script already builds with -gnone and strips, so seeing them here means
  one of those two steps did not take. Check:

      cat ~/Library/Caches/IncantPackage/strip.log

  If the hit is in INSTALL.txt, edit it out. That file is copied into the DMG
  as-is and is read by whoever you send it to.

HELP
	die "Nothing was packaged."
fi
say "Clean. No keys, no paths, no addresses."

# ------------------------------------------------------------------- sign
# Not optional dressing: on Apple Silicon a binary with no valid signature is
# killed by the kernel at launch, and stripping above invalidated whatever the
# linker applied. A failure here has to stop the build, not print a warning
# nobody reads.
#
# With a signing certificate of your own in the keychain (docs/SIGNING.md) the
# app is signed with that. Every release signed with the same certificate
# looks like the same app to macOS, so the people who install it keep their
# Microphone and Accessibility permissions when they update. Without one the
# app is ad hoc signed: it runs, but each new version has to be granted its
# permissions again. Neither is notarized, so the first launch needs Open
# Anyway either way.
sign_and_verify() {
	codesign --force --sign "$1" --timestamp=none "$APP_BUNDLE" 2>"$SCRATCH/codesign.log" \
		&& codesign --verify --strict "$APP_BUNDLE" 2>"$SCRATCH/verify.log"
}

SIGN_IDENTITY="${INCANT_SIGN_IDENTITY:-Incant Signing}"
SIGNED_WITH=""
# No -v: that lists only certificates macOS trusts, and a certificate you made
# yourself signs perfectly well without being trusted.
IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
case "$IDENTITIES" in
	*"\"$SIGN_IDENTITY\""*)
		say "Signing with your certificate \"$SIGN_IDENTITY\"..."
		if sign_and_verify "$SIGN_IDENTITY"; then
			SIGNED_WITH="$SIGN_IDENTITY"
		else
			warn "That certificate would not sign or did not verify. Falling back to ad hoc."
		fi
		;;
esac

if [ -z "$SIGNED_WITH" ]; then
	say "Signing (ad hoc)..."
	sign_and_verify - || {
		cat "$SCRATCH/codesign.log" "$SCRATCH/verify.log" 2>/dev/null || true
		die "Signing failed or did not verify. An unsigned app will not launch on Apple Silicon at all, so this is fatal."
	}
	SIGNATURE_NOTE="ad hoc, verified"
else
	SIGNATURE_NOTE="your certificate \"$SIGNED_WITH\", verified"

	# A certificate can carry an email address, and the signature puts the
	# whole certificate inside the app. The scan above ran before signing, so
	# look once more now that the certificate is in there.
	CERT_EMAIL="$(grep -a -o -E -m1 '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>/dev/null || true)"
	if [ -n "$CERT_EMAIL" ]; then
		die "Your signing certificate carries an email address ($CERT_EMAIL) and it would ship inside the app.
       Make a new certificate with no email in it (docs/SIGNING.md), or package with
       INCANT_SIGN_IDENTITY=none to sign ad hoc this once."
	fi
fi
say "Signature verifies."

# ---------------------------------------------------------------- dmg body
say "Building the disk image..."

# Drag to install: the app on the left, a shortcut to Applications on the right.
ln -s /Applications "$STAGE/Applications"
cp "$PROJECT_DIR/INSTALL.txt" "$STAGE/Read Me First.txt"

rm -f "$DMG_PATH"
hdiutil create \
	-volname "$VOL_NAME" \
	-srcfolder "$STAGE" \
	-ov -format UDZO \
	-fs HFS+ \
	"$DMG_PATH" >"$SCRATCH/dmg.log" 2>&1 \
	|| { tail -20 "$SCRATCH/dmg.log"; die "hdiutil failed. Log: $SCRATCH/dmg.log"; }

hdiutil verify "$DMG_PATH" >>"$SCRATCH/dmg.log" 2>&1 \
	|| die "The disk image did not verify. Log: $SCRATCH/dmg.log"

xattr -cr "$DMG_PATH" 2>/dev/null || true

SIZE="$(du -h "$DMG_PATH" | cut -f1 | tr -d ' ')"

# ------------------------------------------------------------------- done
say "Done."
cat <<INFO

  Disk image:  $DMG_PATH
  Size:        $SIZE
  Build:       $ARCH_NOTE
  Signature:   $SIGNATURE_NOTE
  Contains:    Incant.app, an Applications shortcut, and Read Me First.txt

  It carries no API keys and no personal paths, checked above. Whoever opens it
  drags Incant across and follows the short welcome. There is nothing to sign
  up for and no key to paste.

  Tell them this one thing, because it is the only part that stops people:

    The app is not signed with a paid Apple certificate, so the first launch is
    blocked. On macOS 15 and later, right clicking and choosing Open no longer
    gets around it. They double click, dismiss the warning, then go to
    System Settings, Privacy and Security, scroll down to the line that says
    Incant was blocked, and click Open Anyway.

  That is written out in the Read Me inside the DMG as well.

INFO

open -R "$DMG_PATH" 2>/dev/null || true
