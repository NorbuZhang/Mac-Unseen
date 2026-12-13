#!/bin/zsh
set -euo pipefail
umask 022
ROOT="${0:A:h:h}"
SERVICE="$ROOT/Resources/FanService"
BIN="$1"
OUTPUT="$2"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT/Resources/Info.plist")"
STAGE="$(mktemp -d "$ROOT/work/fan-package.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
PAYLOAD="$STAGE/payload"
label=com.norbu.MacUnseen.fanctld
mkdir -p "$PAYLOAD/Library/LaunchDaemons" "$PAYLOAD/Library/PrivilegedHelperTools"
install -m 755 "$BIN" "$PAYLOAD/Library/PrivilegedHelperTools/$label"
codesign --force --sign - --identifier "$label" "$PAYLOAD/Library/PrivilegedHelperTools/$label"
install -m 644 "$SERVICE/$label.plist" "$PAYLOAD/Library/LaunchDaemons/$label.plist"
pkgbuild --root "$PAYLOAD" --ownership recommended --scripts "$SERVICE/installer" \
    --identifier "$label" --version "$VERSION" --install-location / "$OUTPUT"
