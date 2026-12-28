#!/usr/bin/env bash
# Builds and signs Ithildin.app in ./dist.   Usage: scripts/package.sh [--install] [version]
# SIGN_IDENTITY picks the certificate. Without it the signature is ad hoc and macOS forgets the permissions after
# every build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/dist/Ithildin.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

VERSION="0.2.0"
INSTALL=false
for argument in "$@"; do
    if [[ "$argument" == "--install" ]]; then
        INSTALL=true
    elif [[ "$argument" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
        VERSION="$argument"
    else
        echo "Unknown argument: $argument. Usage: scripts/package.sh [--install] [version]" >&2
        exit 64
    fi
done

INSTALLED=/Applications/Ithildin.app
# New files under a running app can crash it, and it may be recording. It is up to the owner to quit it.
stop_if_running() { # app
    if [[ -n "$(/usr/sbin/lsof -t -- "$1/Contents/MacOS/Ithildin" 2>/dev/null || true)" ]]; then
        echo "$1 is running. Quit it (right-click the notch, Quit Ithildin) and try again." >&2
        exit 1
    fi
}

cd "$ROOT"
stop_if_running "$APP_DIR"
if $INSTALL; then stop_if_running "$INSTALLED"; fi
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
# It may have been opened during the build.
stop_if_running "$APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
for file in Resources/AppIcon.icns LICENSE THIRD_PARTY_NOTICES.md; do
    if [[ -f "$file" ]]; then cp "$file" "$APP_DIR/Contents/Resources/"; fi
done
cp -R LICENSES "$APP_DIR/Contents/Resources/"

cp Resources/Info.plist "$APP_DIR/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP_DIR/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$APP_DIR/Contents/Info.plist"

for binary in ithildin-hook Ithildin; do
    cp "$BIN_DIR/$binary" "$APP_DIR/Contents/MacOS/"
    # Without the debug map, which names the files and folders of the machine that built it.
    strip -S "$APP_DIR/Contents/MacOS/$binary"
done

# Writes the summaries. Without scripts/build-native.sh the app records, but cannot transcribe.
if [[ -x Vendor/bin/llama-server ]]; then
    cp Vendor/bin/llama-server "$APP_DIR/Contents/MacOS/"
    strip -S "$APP_DIR/Contents/MacOS/llama-server"
else
    echo "No Vendor/bin/llama-server: this app will not transcribe." >&2
fi

# From the inside out: the signature of the app covers those of its helpers.
for helper in ithildin-hook llama-server; do
    if [[ -f "$APP_DIR/Contents/MacOS/$helper" ]]; then
        codesign --force --identifier "io.github.4yvi.Ithildin.$helper" --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/MacOS/$helper"
    fi
done
codesign --force --sign "$SIGN_IDENTITY" "$APP_DIR"
codesign --verify --strict "$APP_DIR"

if $INSTALL; then
    stop_if_running "$INSTALLED"
    rm -rf "$INSTALLED"
    ditto "$APP_DIR" "$INSTALLED"
    # One copy only, or Spotlight may start the one in the build folder.
    rm -rf "$APP_DIR"
    APP_DIR="$INSTALLED"
fi
echo "Built: $APP_DIR"
