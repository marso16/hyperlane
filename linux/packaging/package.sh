#!/usr/bin/env bash
set -euo pipefail

VERSION=""
BUNDLE="build/linux/x64/release/bundle"
OUT="dist"
APPIMAGETOOL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --bundle) BUNDLE="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --appimagetool) APPIMAGETOOL="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$VERSION" ]]; then
  echo "Missing --version" >&2
  exit 2
fi
if [[ ! -f "$BUNDLE/hyperlane" ]]; then
  echo "Missing bundle binary at $BUNDLE/hyperlane" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DESKTOP="$ROOT/linux/packaging/hyperlane.desktop"
ICON="$ROOT/assets/brand/hyperlane-logo-512.png"
METAINFO_IN="$ROOT/linux/packaging/dev.hyperlane.hyperlane.metainfo.xml"

mkdir -p "$OUT"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# --- AppStream metadata, stamped with this release ----------------------------
METAINFO="$STAGE/dev.hyperlane.hyperlane.metainfo.xml"
sed -e "s/@VERSION@/${VERSION}/g" -e "s/@DATE@/$(date -u +%Y-%m-%d)/g" "$METAINFO_IN" > "$METAINFO"
if command -v appstreamcli >/dev/null; then
  appstreamcli validate --no-net --explain "$METAINFO"
fi

# --- .deb package -----------------------------------------------------------
DEB="$STAGE/deb"
mkdir -p \
  "$DEB/DEBIAN" \
  "$DEB/opt/hyperlane" \
  "$DEB/usr/bin" \
  "$DEB/usr/share/applications" \
  "$DEB/usr/share/metainfo" \
  "$DEB/usr/share/icons/hicolor/512x512/apps"

cp -a "$BUNDLE/." "$DEB/opt/hyperlane/"
chmod 755 "$DEB/opt/hyperlane/hyperlane"
ln -s /opt/hyperlane/hyperlane "$DEB/usr/bin/hyperlane"
cp "$DESKTOP" "$DEB/usr/share/applications/dev.hyperlane.hyperlane.desktop"
cp "$ICON" "$DEB/usr/share/icons/hicolor/512x512/apps/hyperlane.png"
cp "$METAINFO" "$DEB/usr/share/metainfo/dev.hyperlane.hyperlane.metainfo.xml"

# Debian package versions must start with a digit and use ~ before pre-release tags.
DEB_VERSION="${VERSION/-/\~}"

cat > "$DEB/DEBIAN/control" <<EOF
Package: hyperlane
Version: ${DEB_VERSION}
Section: net
Priority: optional
Architecture: amd64
Maintainer: Hyperlane <https://github.com/marso16/hyperlane>
Depends: libgtk-3-0, libglib2.0-0, libstdc++6, liblzma5
Recommends: zenity | kdialog, xdg-utils
Homepage: https://github.com/marso16/hyperlane
Description: Super-fast LAN file transfer
 Send and receive files and text over your local network with end-to-end encryption.
EOF

find "$DEB" -type d -exec chmod 755 {} +
chmod 755 "$DEB/opt/hyperlane/hyperlane"
chmod 644 "$DEB/DEBIAN/control" \
  "$DEB/usr/share/applications/dev.hyperlane.hyperlane.desktop" \
  "$DEB/usr/share/icons/hicolor/512x512/apps/hyperlane.png" \
  "$DEB/usr/share/metainfo/dev.hyperlane.hyperlane.metainfo.xml"

dpkg-deb --build --root-owner-group "$DEB" "$OUT/hyperlane-linux-x64.deb"

# --- AppImage ---------------------------------------------------------------
if [[ -z "$APPIMAGETOOL" ]]; then
  APPIMAGETOOL="$(command -v appimagetool || true)"
fi

if [[ -n "$APPIMAGETOOL" ]]; then
  APPDIR="$STAGE/Hyperlane.AppDir"
  mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/share/metainfo" "$APPDIR/usr/share/applications"
  cp -a "$BUNDLE/." "$APPDIR/usr/bin/"
  chmod 755 "$APPDIR/usr/bin/hyperlane"
  cp "$DESKTOP" "$APPDIR/dev.hyperlane.hyperlane.desktop"
  cp "$DESKTOP" "$APPDIR/usr/share/applications/dev.hyperlane.hyperlane.desktop"
  cp "$METAINFO" "$APPDIR/usr/share/metainfo/dev.hyperlane.hyperlane.appdata.xml"
  cp "$ICON" "$APPDIR/hyperlane.png"
  cp "$ICON" "$APPDIR/.DirIcon"

  cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/hyperlane" "$@"
EOF
  chmod 755 "$APPDIR/AppRun"

  APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "$APPIMAGETOOL" \
    "$APPDIR" "$OUT/hyperlane-linux-x64.AppImage"
fi
