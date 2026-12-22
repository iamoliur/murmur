#!/bin/bash
# Installs the latest Murmur release into /Applications (or $INSTALL_DIR).
#   curl -fsSL https://raw.githubusercontent.com/iamoliur/murmur/main/install.sh | bash
set -euo pipefail
REPO="iamoliur/murmur"
DEST="${INSTALL_DIR:-/Applications}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

[ "$(uname -m)" = "arm64" ] || { echo "Murmur needs an Apple Silicon Mac."; exit 1; }
echo "Finding the latest release..."
URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | grep -o '"browser_download_url": *"[^"]*Murmur\.zip"' | cut -d'"' -f4)"
[ -n "$URL" ] || { echo "Could not find Murmur.zip in the latest release."; exit 1; }
echo "Downloading $URL"
curl -fL --progress-bar "$URL" -o "$TMP/Murmur.zip"
if curl -fsSL "${URL%Murmur.zip}SHA256.txt" -o "$TMP/SHA256.txt" 2>/dev/null; then
  (cd "$TMP" && grep " Murmur.zip" SHA256.txt | shasum -a 256 -c -) || { echo "Checksum mismatch, aborting."; exit 1; }
fi
ditto -x -k "$TMP/Murmur.zip" "$TMP"
pkill -x Murmur 2>/dev/null || true
rm -rf "$DEST/Murmur.app"
ditto "$TMP/Murmur.app" "$DEST/Murmur.app"
xattr -dr com.apple.quarantine "$DEST/Murmur.app" 2>/dev/null || true
echo "Installed $DEST/Murmur.app"
[ -n "${INSTALL_DIR:-}" ] || open "$DEST/Murmur.app"
