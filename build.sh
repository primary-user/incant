#!/bin/bash
#
# Incant build script.
# Compiles the Swift package, assembles a self contained Incant.app,
# ad-hoc signs it, and offers to install it to /Applications.
#
# Run:  ./build.sh          (or double-click "Build Incant.command")
#
set -euo pipefail

cd "$(dirname "$0")"
PROJECT_DIR="$(pwd)"

APP_NAME="Incant"
APP_BUNDLE="$PROJECT_DIR/$APP_NAME.app"

# Build outside the project folder. The project lives in Google Drive and we do
# not want thousands of intermediate object files syncing to the cloud.
SCRATCH="$HOME/Library/Caches/IncantBuild"

say()  { printf "\033[1;38;5;208m==>\033[0m %s\n" "$1"; }
warn() { printf "\033[1;33m[warn]\033[0m %s\n" "$1"; }
die()  { printf "\033[1;31m[error]\033[0m %s\n" "$1"; exit 1; }

# ---------------------------------------------------------------- checks
command -v swift >/dev/null 2>&1 || die "Swift not found. Install Xcode Command Line Tools with:  xcode-select --install"

OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [ "$OS_MAJOR" -lt 26 ]; then
	die "Incant needs macOS 26 or later. This Mac is on $(sw_vers -productVersion).
       Both the speech model and the cleanup model are OS features that arrived
       in 26, and there is no network service to fall back to."
fi

say "Using $(swift --version 2>&1 | head -n1)"

# ---------------------------------------------------------------- compile
say "Compiling (release). First run takes a minute or two."
mkdir -p "$SCRATCH"
swift build -c release --scratch-path "$SCRATCH"

BIN_PATH="$(swift build -c release --scratch-path "$SCRATCH" --show-bin-path)"
[ -f "$BIN_PATH/$APP_NAME" ] || die "Build succeeded but the binary is missing at $BIN_PATH/$APP_NAME"

# ---------------------------------------------------------------- icon
# Pre-rendered from Icon/incant-icon-ember.svg, so the build needs no SVG
# renderer and the icon cannot drift from the artwork.
say "Building the app icon..."
ICNS="$SCRATCH/AppIcon.icns"
ICON_OK=1
if [ -d "$PROJECT_DIR/Resources/AppIcon.iconset" ]; then
	iconutil -c icns "$PROJECT_DIR/Resources/AppIcon.iconset" -o "$ICNS" 2>"$SCRATCH/icon.log" || ICON_OK=0
else
	ICON_OK=0
fi
[ "$ICON_OK" = "1" ] || warn "Icon build failed, the app gets the generic one. Log: $SCRATCH/icon.log"

# ---------------------------------------------------------------- bundle
say "Assembling $APP_NAME.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"
[ "$ICON_OK" = "1" ] && cp "$ICNS" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Incant's own start, stop, cancel and error sounds. If they are missing the
# app falls back to the system sounds, so this is a warning and not a stop.
cp "$PROJECT_DIR"/Resources/Sounds/*.wav "$APP_BUNDLE/Contents/Resources/" 2>/dev/null \
	|| warn "Sounds not copied. The app will use the system sounds instead."

# Stamp the project folder in, so the debug log lands somewhere readable while
# a problem is being chased. package.sh deliberately does not do this.
/usr/libexec/PlistBuddy -c "Add :IncantLogDirectory string $PROJECT_DIR" \
	"$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true

xattr -cr "$APP_BUNDLE" 2>/dev/null || true

# ---------------------------------------------------------------- sign
# A certificate of your own, made once, gives every build the same identity,
# and macOS then keeps Accessibility and Microphone from one build to the next.
# Without one the build is ad hoc signed. That works, but every build looks
# like a brand new app to macOS and the permissions have to be granted again.
# Making the certificate takes a minute: see docs/SIGNING.md.
SIGN_IDENTITY="${INCANT_SIGN_IDENTITY:-Incant Signing}"
SIGNED_WITH=""
# No -v here. That flag lists only certificates macOS trusts, and a
# certificate you made yourself signs perfectly well without being trusted.
IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
case "$IDENTITIES" in
	*"\"$SIGN_IDENTITY\""*)
		say "Signing with your certificate \"$SIGN_IDENTITY\"..."
		if codesign --force --sign "$SIGN_IDENTITY" "$APP_BUNDLE" 2>"$SCRATCH/codesign.log"; then
			SIGNED_WITH="$SIGN_IDENTITY"
		else
			warn "That certificate would not sign, so this build is ad hoc signed instead."
			warn "Log: $SCRATCH/codesign.log"
		fi
		;;
esac
if [ -z "$SIGNED_WITH" ]; then
	say "Signing (ad hoc)..."
	codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1 || warn "Ad hoc signing failed."
fi
touch "$APP_BUNDLE"

if [ -n "$SIGNED_WITH" ]; then
	PERMISSIONS_NOTE="  Signed with your certificate \"$SIGNED_WITH\", so macOS keeps Microphone and
  Accessibility from the last build signed the same way. The very first build
  signed this way still needs Accessibility granted once: open System Settings >
  Privacy & Security > Accessibility, remove Incant with the minus button, then
  add it back."
else
	PERMISSIONS_NOTE="  This build is ad hoc signed, so macOS sees a brand new app. If the hold key
  stops working, open System Settings > Privacy & Security > Accessibility,
  remove Incant with the minus button, then add it back.

  To stop that happening on every build, make a signing certificate once.
  It takes a minute: see docs/SIGNING.md."
fi

# ---------------------------------------------------------------- done
say "Done."
cat <<INFO

  Built:  $APP_BUNDLE

  Nothing to configure. No keys, no accounts. Transcription and cleanup both
  run on this Mac.

  First launch:
    1. Say yes to Microphone.
    2. Turn on Accessibility when it asks, so it can paste where your cursor is.
    3. Hold Control and Option, talk, let go.

  Incant lives in the menu bar. It only shows in the Dock while its window
  is open.

  Cleanup needs Apple Intelligence switched on in System Settings. Without it
  you still get dictation, just the raw transcript.

$PERMISSIONS_NOTE

INFO

if [ -w /Applications ]; then
	if [ "${INCANT_AUTO_INSTALL:-0}" = "1" ]; then
		reply="Y"
	else
		printf "Install it to /Applications now? [Y/n] "
		read -r reply
	fi
	case "$reply" in
		[Nn]*) open -R "$APP_BUNDLE" 2>/dev/null || true ;;
		*)
			# The copy that is running has to go before it is replaced, or the
			# old one carries on in memory and the new build never starts.
			if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
				say "Quitting the Incant that is running..."
				pkill -x "$APP_NAME" 2>/dev/null || true
				for _ in 1 2 3 4 5 6 7 8; do
					pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
					sleep 0.5
				done
			fi
			rm -rf "/Applications/$APP_NAME.app"
			cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
			say "Installed to /Applications/$APP_NAME.app"
			if open "/Applications/$APP_NAME.app" 2>/dev/null; then
				say "Incant is running. Look for the rune in the menu bar."
			else
				open -R "/Applications/$APP_NAME.app" 2>/dev/null || true
			fi
			;;
	esac
else
	warn "Could not write to /Applications. Drag Incant.app there yourself."
	open -R "$APP_BUNDLE" 2>/dev/null || true
fi
