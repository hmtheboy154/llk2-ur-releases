#!/usr/bin/env bash
set -euo pipefail

# Build and package KAWAI連連看2 — Unofficial Remastered (llk2-launcher.exe + llk2-qt.exe)
# into a standalone Windows x64 .zip archive inside MSYS2 UCRT64.
#
# Notes:
#   - Omits portable.txt by default so user data (assets/, mods/, config.json, scores.json)
#     persists in %APPDATA%\llk2 when users replace the folder with a newer release.
#   - Bundles official Python 3.12.10 Windows x64 Embeddable Package in python/ so
#     drag-and-drop asset extraction in llk2-launcher.exe works on any fresh Windows PC
#     without installing Python or MSYS2.
#
# Usage:
#   build_windows_zip.sh <llk2_re_src_dir> <out_dir> [release_version]

SRC_DIR="$(cygpath -u "${1:?Usage: build_windows_zip.sh <llk2_re_src_dir> <out_dir> [release_version]}")"
OUT_DIR="$(mkdir -p "$(cygpath -u "${2:?Missing out_dir}")" && cd "$(cygpath -u "$2")" && pwd)"
RELEASE_VERSION="${3:-dev}"

PYTHON_EMBED_VER="3.12.10"
PYTHON_EMBED_URL="https://www.python.org/ftp/python/${PYTHON_EMBED_VER}/python-${PYTHON_EMBED_VER}-embed-amd64.zip"
PYTHON_EMBED_SHA256="4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3"

WORK_DIR="${WORK_DIR:-$(mktemp -d)}"
BUILD_DIR="$WORK_DIR/build"
BUNDLE_NAME="KAWAI-LLK2-Remastered-${RELEASE_VERSION}-windows-x64"
STAGE_DIR="$WORK_DIR/stage/$BUNDLE_NAME"
PY_CACHE="${PYTHON_EMBED_CACHE:-$WORK_DIR/python-embed.zip}"

mkdir -p "$BUILD_DIR" "$STAGE_DIR" "$OUT_DIR"

echo "=== [1/6] Configuring & building llk2-qt.exe + llk2-launcher.exe (Release) ==="
cmake -S "$SRC_DIR" -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DLLK2_UI_QT=ON \
    -DLLK2_LAUNCHER=ON \
    -DLLK2_UI_IMGUI=OFF \
    -DLLK2_UI_BUI=OFF \
    -DLLK2_BUILD_TESTS=ON

cmake --build "$BUILD_DIR" -j"$(nproc)"

echo "=== [2/6] Running core unit tests ==="
ctest --test-dir "$BUILD_DIR" -R "^(test_checklink|test_shifts|test_scoring_hst)$" --output-on-failure

echo "=== [3/6] Staging standalone Windows bundle ==="
cp "$BUILD_DIR/llk2-launcher.exe" "$STAGE_DIR/"
cp "$BUILD_DIR/llk2-qt.exe"       "$STAGE_DIR/"

if [ -f "$BUILD_DIR/soundfont.sf2" ]; then
    cp "$BUILD_DIR/soundfont.sf2" "$STAGE_DIR/soundfont.sf2"
elif [ -f "$SRC_DIR/subprojects/GeneralUser-GS/GeneralUser-GS.sf2" ]; then
    cp "$SRC_DIR/subprojects/GeneralUser-GS/GeneralUser-GS.sf2" "$STAGE_DIR/soundfont.sf2"
else
    echo "ERROR: GeneralUser-GS.sf2 not found!" >&2
    exit 1
fi

mkdir -p "$STAGE_DIR/tools" "$STAGE_DIR/locales" "$STAGE_DIR/licenses"
cp "$SRC_DIR/tools/extract_assets.py" "$SRC_DIR/tools/unpack_aspack.py" "$STAGE_DIR/tools/"
cp "$SRC_DIR/locales/"*.json "$STAGE_DIR/locales/"
cp "$SRC_DIR/LICENSE" "$STAGE_DIR/LICENSE.txt"
for lic in "$SRC_DIR/subprojects/GeneralUser-GS/documentation/LICENSE.txt" \
           "$SRC_DIR/subprojects/GeneralUser-GS/LICENSE.txt" \
           "$SRC_DIR/subprojects/GeneralUser-GS/README.md"; do
    if [ -f "$lic" ]; then
        cp "$lic" "$STAGE_DIR/licenses/GeneralUser-GS-$(basename "$lic")"
    fi
done

echo "=== [4/6] Deploying Qt 6 plugins & transitive MSYS2 UCRT64 DLLs ==="
windeployqt6 --no-translations --no-opengl-sw --release \
    "$STAGE_DIR/llk2-qt.exe" \
    "$STAGE_DIR/llk2-launcher.exe"

# Ensure offscreen QPA plugin is available for headless smoke testing
if [ -f "/ucrt64/share/qt6/plugins/platforms/qoffscreen.dll" ] && [ ! -f "$STAGE_DIR/platforms/qoffscreen.dll" ]; then
    mkdir -p "$STAGE_DIR/platforms"
    cp "/ucrt64/share/qt6/plugins/platforms/qoffscreen.dll" "$STAGE_DIR/platforms/"
fi

# Copy all transitive /ucrt64/bin DLLs (SDL3, FreeType, libstdc++, ICU, HarfBuzz, etc.)
for pass in 1 2 3; do
    ldd "$STAGE_DIR"/*.exe "$STAGE_DIR"/*.dll "$STAGE_DIR"/*/*.dll 2>/dev/null \
        | awk '/\/ucrt64\/bin\// {print $3}' \
        | sort -u \
        | xargs -r -I{} cp -u "{}" "$STAGE_DIR/"
done

echo "=== [5/6] Bundling official Python ${PYTHON_EMBED_VER} Embeddable Package ==="
if [ ! -f "$PY_CACHE" ]; then
    curl -fsSL "$PYTHON_EMBED_URL" -o "$PY_CACHE"
fi
echo "${PYTHON_EMBED_SHA256}  ${PY_CACHE}" | sha256sum -c -
mkdir -p "$STAGE_DIR/python"
unzip -q -o "$PY_CACHE" -d "$STAGE_DIR/python"

# Ensure no portable.txt is shipped by default (user data persists in %APPDATA%\llk2)
rm -f "$STAGE_DIR/portable.txt"

echo "=== [6/6] Running isolated standalone smoke tests (clean Windows-only PATH) ==="
SMOKE_DIR="$(mktemp -d)"
STAGE_WIN="$(cygpath -w "$STAGE_DIR")"
SMOKE_WIN="$(cygpath -w "$SMOKE_DIR")"

# Hide /ucrt64/bin and system Python completely to verify 100% self-contained portability
env -i \
    SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" \
    WINDIR="${WINDIR:-C:\\Windows}" \
    TEMP="${TEMP:-C:\\Windows\\Temp}" \
    TMP="${TMP:-C:\\Windows\\Temp}" \
    PATH="/c/Windows/System32:/c/Windows" \
    "$STAGE_DIR/python/python.exe" "$STAGE_WIN\\tools\\extract_assets.py" --help >/dev/null

echo "[PASS] Bundled embeddable Python + extract_assets.py verified under clean PATH"

env -i \
    SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" \
    WINDIR="${WINDIR:-C:\\Windows}" \
    TEMP="${TEMP:-C:\\Windows\\Temp}" \
    TMP="${TMP:-C:\\Windows\\Temp}" \
    APPDATA="$SMOKE_WIN" \
    USERPROFILE="$SMOKE_WIN" \
    QT_QPA_PLATFORM="offscreen" \
    SDL_AUDIODRIVER="dummy" \
    PATH="/c/Windows/System32:/c/Windows" \
    "$STAGE_DIR/llk2-launcher.exe" --data-dir "$SMOKE_WIN" --smoke-test

echo "[PASS] llk2-launcher.exe --smoke-test verified under clean PATH"

# Verify zero unresolved non-system DLL references on both executables
MISSING_DLLS="$(ldd "$STAGE_DIR/llk2-launcher.exe" "$STAGE_DIR/llk2-qt.exe" | grep -i "not found" || true)"
if [ -n "$MISSING_DLLS" ]; then
    echo "ERROR: Missing DLL dependencies detected:" >&2
    echo "$MISSING_DLLS" >&2
    exit 1
fi
rm -rf "$SMOKE_DIR"

ZIP_PATH="$OUT_DIR/${BUNDLE_NAME}.zip"
rm -f "$ZIP_PATH"
(
    cd "$WORK_DIR/stage"
    zip -r -9 "$ZIP_PATH" "$BUNDLE_NAME" >/dev/null
)

ls -lh "$ZIP_PATH"
echo "=== Windows release zip ready: $ZIP_PATH ==="
