#!/usr/bin/env bash
set -euo pipefail

# Build and package KAWAI連連看2 — Unofficial Remastered (llk2-launcher + llk2-qt)
# into a standalone Linux AppImage (x86_64 or aarch64, detected from host arch).
#
# Usage:
#   build_appimage.sh <llk2_re_src_dir> <out_dir> [release_version]

SRC_DIR="$(readlink -f "${1:?Usage: build_appimage.sh <llk2_re_src_dir> <out_dir> [release_version]}")"
OUT_DIR="$(mkdir -p "${2:?Missing out_dir}" && readlink -f "$2")"
RELEASE_VERSION="${3:-dev}"

HOST_ARCH="${ARCH:-$(uname -m)}"
case "$HOST_ARCH" in
    x86_64|aarch64) ;;
    arm64) HOST_ARCH="aarch64" ;;
    *)
        echo "ERROR: Unsupported Linux architecture: $HOST_ARCH (expected x86_64 or aarch64)" >&2
        exit 1
        ;;
esac

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
WORK_DIR="${WORK_DIR:-$(mktemp -d)}"
BUILD_DIR="$WORK_DIR/build"
APPDIR="$WORK_DIR/AppDir"
TOOLS_CACHE="${LINUXDEPLOY_CACHE:-$WORK_DIR/tools}"

mkdir -p "$BUILD_DIR" "$APPDIR" "$TOOLS_CACHE" "$OUT_DIR"

echo "=== [1/5] Configuring & building llk2-qt + llk2-launcher ($HOST_ARCH, Release) ==="
cmake -S "$SRC_DIR" -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DLLK2_UI_QT=ON \
    -DLLK2_LAUNCHER=ON \
    -DLLK2_UI_IMGUI=OFF \
    -DLLK2_UI_BUI=OFF \
    -DLLK2_BUILD_TESTS=ON

cmake --build "$BUILD_DIR" -j"$(nproc)"

echo "=== [2/5] Running core unit tests ==="
ctest --test-dir "$BUILD_DIR" -R "^(test_checklink|test_shifts|test_scoring_hst)$" --output-on-failure

echo "=== [3/5] Staging AppDir ==="
install -Dm755 "$BUILD_DIR/llk2-launcher" "$APPDIR/usr/bin/llk2-launcher"
install -Dm755 "$BUILD_DIR/llk2-qt"       "$APPDIR/usr/bin/llk2-qt"
if command -v strip >/dev/null 2>&1; then
    strip --strip-unneeded "$APPDIR/usr/bin/llk2-launcher" "$APPDIR/usr/bin/llk2-qt" || true
fi

# Bundled read-only resources discovered via $APPDIR/usr/share/llk2
mkdir -p "$APPDIR/usr/share/llk2/tools" \
         "$APPDIR/usr/share/llk2/locales" \
         "$APPDIR/usr/share/licenses/llk2"

if [ -f "$BUILD_DIR/soundfont.sf2" ]; then
    install -Dm644 "$BUILD_DIR/soundfont.sf2" "$APPDIR/usr/share/llk2/soundfont.sf2"
elif [ -f "$SRC_DIR/subprojects/GeneralUser-GS/GeneralUser-GS.sf2" ]; then
    install -Dm644 "$SRC_DIR/subprojects/GeneralUser-GS/GeneralUser-GS.sf2" "$APPDIR/usr/share/llk2/soundfont.sf2"
else
    echo "ERROR: GeneralUser-GS.sf2 not found! Make sure subprojects/GeneralUser-GS is initialized." >&2
    exit 1
fi

install -Dm755 "$SRC_DIR/tools/extract_assets.py" "$APPDIR/usr/share/llk2/tools/extract_assets.py"
install -Dm644 "$SRC_DIR/tools/unpack_aspack.py"  "$APPDIR/usr/share/llk2/tools/unpack_aspack.py"
cp -a "$SRC_DIR/locales/"*.json "$APPDIR/usr/share/llk2/locales/"

# No custom icon is shipped; generate a minimal transparent 64x64 PNG at build time
# solely to satisfy appimagetool/linuxdeploy's mandatory Icon/.DirIcon check.
PLACEHOLDER_ICON="$WORK_DIR/llk2-launcher.png"
python3 - "$PLACEHOLDER_ICON" <<'PYEOF'
import struct, sys, zlib
w, h = 64, 64
raw = b"".join(b"\x00" + b"\x00\x00\x00\x00" * w for _ in range(h))
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
with open(sys.argv[1], "wb") as f:
    f.write(png)
PYEOF
install -Dm644 "$PLACEHOLDER_ICON" "$APPDIR/usr/share/icons/hicolor/64x64/apps/llk2-launcher.png"

install -Dm644 "$SCRIPT_DIR/llk2-launcher.desktop" "$APPDIR/usr/share/applications/llk2-launcher.desktop"
install -Dm644 "$SRC_DIR/LICENSE" "$APPDIR/usr/share/licenses/llk2/LICENSE"
for lic in "$SRC_DIR/subprojects/GeneralUser-GS/documentation/LICENSE.txt" \
           "$SRC_DIR/subprojects/GeneralUser-GS/LICENSE.txt" \
           "$SRC_DIR/subprojects/GeneralUser-GS/README.md"; do
    if [ -f "$lic" ]; then
        install -Dm644 "$lic" "$APPDIR/usr/share/licenses/llk2/GeneralUser-GS-$(basename "$lic")"
    fi
done

echo "=== [4/5] Deploying Qt 6 & libraries with linuxdeploy ($HOST_ARCH) ==="
LINUXDEPLOY="$TOOLS_CACHE/linuxdeploy-${HOST_ARCH}.AppImage"
LINUXDEPLOY_QT="$TOOLS_CACHE/linuxdeploy-plugin-qt-${HOST_ARCH}.AppImage"

if [ ! -x "$LINUXDEPLOY" ]; then
    curl -fsSL "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-${HOST_ARCH}.AppImage" -o "$LINUXDEPLOY"
    chmod +x "$LINUXDEPLOY"
fi
if [ ! -x "$LINUXDEPLOY_QT" ]; then
    curl -fsSL "https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-${HOST_ARCH}.AppImage" -o "$LINUXDEPLOY_QT"
    chmod +x "$LINUXDEPLOY_QT"
fi

# Locate Qt 6 qmake for linuxdeploy-plugin-qt
if [ -z "${QMAKE:-}" ]; then
    for cand in /usr/lib/qt6/bin/qmake /usr/bin/qmake6 /usr/lib64/qt6/bin/qmake "$(command -v qmake6 2>/dev/null || true)" "$(command -v qmake 2>/dev/null || true)"; do
        if [ -n "$cand" ] && [ -x "$cand" ]; then
            export QMAKE="$cand"
            break
        fi
    done
fi
echo "Using QMAKE=${QMAKE:-<auto>}"

# Collect optional Qt platform plugins that actually exist on this system
QT_PLUGINS_DIR="$("$QMAKE" -query QT_INSTALL_PLUGINS 2>/dev/null || true)"
EXTRA_PLATFORMS=""
if [ -n "$QT_PLUGINS_DIR" ] && [ -d "$QT_PLUGINS_DIR/platforms" ]; then
    for p in libqxcb.so libqoffscreen.so libqwayland-generic.so libqwayland-egl.so; do
        if [ -f "$QT_PLUGINS_DIR/platforms/$p" ]; then
            EXTRA_PLATFORMS="${EXTRA_PLATFORMS:+${EXTRA_PLATFORMS};}$p"
        fi
    done
fi
echo "Extra Qt platform plugins: ${EXTRA_PLATFORMS:-<default>}"

OUT_FILENAME="KAWAI-LLK2-Remastered-${RELEASE_VERSION}-${HOST_ARCH}.AppImage"
OUT_APPIMAGE="$OUT_DIR/$OUT_FILENAME"
export APPIMAGE_EXTRACT_AND_RUN=1
export NO_STRIP=1
export ARCH="$HOST_ARCH"
export LDAI_OUTPUT="$OUT_APPIMAGE"
export EXTRA_PLATFORM_PLUGINS="$EXTRA_PLATFORMS"
export EXTRA_QT_PLUGINS="imageformats;iconengines;wayland-decoration-client;wayland-graphics-integration-client;wayland-shell-integration"

chmod +x "$SCRIPT_DIR/AppRun"

(
    cd "$OUT_DIR"
    PATH="$TOOLS_CACHE:$PATH" "$LINUXDEPLOY" \
        --appdir "$APPDIR" \
        --executable "$APPDIR/usr/bin/llk2-launcher" \
        --executable "$APPDIR/usr/bin/llk2-qt" \
        --desktop-file "$APPDIR/usr/share/applications/llk2-launcher.desktop" \
        --icon-file "$APPDIR/usr/share/icons/hicolor/64x64/apps/llk2-launcher.png" \
        --custom-apprun "$SCRIPT_DIR/AppRun" \
        --plugin qt \
        --output appimage
)

if [ ! -f "$OUT_APPIMAGE" ]; then
    # Fallback in case linuxdeploy wrote into CWD with a slightly different name
    CAND="$(find "$OUT_DIR" -maxdepth 1 -name '*.AppImage' | head -n 1 || true)"
    if [ -n "$CAND" ] && [ "$CAND" != "$OUT_APPIMAGE" ]; then
        mv -f "$CAND" "$OUT_APPIMAGE"
    fi
fi
chmod +x "$OUT_APPIMAGE"
ls -lh "$OUT_APPIMAGE"

echo "=== [5/5] Smoke-testing packaged AppImage ==="
SMOKE_DIR="$(mktemp -d)"
APPIMAGE_EXTRACT_AND_RUN=1 QT_QPA_PLATFORM=offscreen SDL_AUDIODRIVER=dummy \
    "$OUT_APPIMAGE" --data-dir "$SMOKE_DIR" --smoke-test
rm -rf "$SMOKE_DIR"

echo "=== AppImage ready: $OUT_APPIMAGE ==="
