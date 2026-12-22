#!/bin/bash
# Builds AKP03DockApp and packages it into a proper macOS .app bundle
# so it gets a stable bundle identifier (needed for Accessibility/TCC
# permissions to persist across rebuilds) and can be launched normally.
set -euo pipefail

# Release by default: the debug build runs the per-pixel icon dither and the SwiftUI preview
# unoptimised, which made the installed app visibly sluggish. Pass "debug" to override.
CONFIG="${1:-release}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/$CONFIG"
APP_NAME="AKP03 Dock.app"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME"

echo "==> Building ($CONFIG)..."
swift build -c "$CONFIG" --package-path "$ROOT_DIR" --product AKP03DockApp
# The CLI too: a stale akp03-cli would not know the control commands and would open the deck itself.
swift build -c "$CONFIG" --package-path "$ROOT_DIR" --product akp03-cli

echo "==> Assembling app bundle at $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/AKP03DockApp" "$APP_BUNDLE/Contents/MacOS/AKP03DockApp"
cp "$ROOT_DIR/scripts/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

# Resources (fonts and their licence) go into Contents/Resources by hand rather than through
# SwiftPM's `resources:`, which emits a sidecar bundle at the .app root — a location code
# signing rejects as unsealed content.
if [ -d "$ROOT_DIR/Resources" ]; then
    find "$ROOT_DIR/Resources" -type f ! -name ".DS_Store" -exec cp {} "$APP_BUNDLE/Contents/Resources/" \;
fi

# Code signing identity matters more than it looks.
#
# TCC (Accessibility, Input Monitoring, ...) does not grant permission to a bundle
# identifier — it stores a *code signing requirement* alongside the grant. For an
# **ad-hoc** signature that requirement pins the binary's cdhash, which changes on every
# single rebuild. The result is the worst kind of failure: System Settings keeps showing
# the app as allowed (ticked and all), while `AXIsProcessTrusted()` returns false and every
# synthetic keystroke and scroll is silently dropped. This cost a debugging session once.
#
# Signing with a real Apple Development certificate makes the stored requirement key off
# the certificate + bundle ID instead, so the grant survives rebuilds and you only have to
# approve the app once. `SIGN_IDENTITY` can override the auto-detected identity; if no
# certificate is available at all we fall back to ad-hoc, and warn about what that means.
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -m1 -E '"(Apple Development|Developer ID Application)' \
    | sed -E 's/.*"(.*)"/\1/')}"

if [ -n "$SIGN_IDENTITY" ]; then
    echo "==> Code signing as: $SIGN_IDENTITY"
    # No --deep: it is deprecated, and there are no nested bundles to sign here.
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    echo "==> WARNING: no signing certificate found — falling back to ad-hoc."
    echo "    Accessibility permission will be revoked on every rebuild (TCC pins the cdhash)."
    codesign --force --sign - "$APP_BUNDLE"
fi

echo "==> Signed with cdhash: $(codesign -dv --verbose=4 "$APP_BUNDLE" 2>&1 | awk -F= '/^CDHash/{print $2}')"

# Install into /Applications.
#
# The app is *staged* in dist/ and only then copied, rather than being built in place: dist/ is
# wiped at the start of every build, and doing that to the installed copy would leave nothing
# runnable if a build failed halfway.
#
# /Applications matters for more than tidiness. TCC permissions — Accessibility, and Full Disk
# Access if the notification feature is used — are granted to a specific app, and pointing those
# at a bundle inside a build directory that gets deleted on every rebuild is asking for trouble.
# Launch-at-login records a path too.
#
# Set INSTALL_DIR to override, or NO_INSTALL=1 to stage only.
INSTALL_DIR="${INSTALL_DIR:-/Applications}"

if [ "${NO_INSTALL:-0}" = "1" ]; then
    echo "==> Staged only (NO_INSTALL=1): $APP_BUNDLE"
    exit 0
fi

INSTALLED="$INSTALL_DIR/$APP_NAME"

if pgrep -x AKP03DockApp >/dev/null 2>&1; then
    echo "==> NOTE: AKP03 Dock is running; quit it before the new build takes effect."
fi

echo "==> Installing to $INSTALLED"
# Replace rather than merge: `cp -R` over an existing bundle leaves stale files behind from
# whatever the previous build contained.
rm -rf "$INSTALLED"
cp -R "$APP_BUNDLE" "$INSTALLED"
# Re-register with Launch Services so a changed icon shows up: otherwise the Dock and Finder keep
# serving whatever icon they cached for this path, which for this app was a blank placeholder.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED" || true

# Remove the staged copy once it is installed.
#
# Two bundles with the same identifier confuse macOS: Launch Services resolved
# com.akp03dock.app to the dist/ copy first, which means `open -b` and launch-at-login could
# latch onto a bundle that the next build deletes. Staging is meant to be transient.
rm -rf "$APP_BUNDLE"

echo "==> Done: $INSTALLED"
echo "    Launch with: open \"$INSTALLED\""
