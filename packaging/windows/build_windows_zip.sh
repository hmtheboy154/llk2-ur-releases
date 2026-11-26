#!/usr/bin/env bash
set -euo pipefail

# Build and package KAWAI連連看2 — Unofficial Remastered (llk2-launcher.exe + llk2-qt.exe)
# into a standalone Windows 64-bit .zip archive inside MSYS2:
#   - UCRT64     -> Windows x64   (KAWAI-LLK2-Remastered-<ver>-windows-x64.zip)
#   - CLANGARM64 -> Windows arm64 (KAWAI-LLK2-Remastered-<ver>-windows-arm64.zip)
#
# Notes:
#   - Omits portable.txt by default so user data (assets/, mods/, config.json, scores.json)
#     persists in %APPDATA%\llk2 when users replace the folder with a newer release.
#   - Bundles official Python 3.12.10 Windows Embeddable Package (amd64 or arm64) in python/
#     so drag-and-drop asset extraction works on any fresh Windows PC without installing Python.
#
# Usage:
#   build_windows_zip.sh <llk2_re_src_dir> <out_dir> [release_version]

SRC_DIR="$(cygpath -u "${1:?Usage: build_windows_zip.sh <llk2_re_src_dir> <out_dir> [release_version]}")"
OUT_DIR="$(mkdir -p "$(cygpath -u "${2:?Missing out_dir}")" && cd "$(cygpath -u "$2")" && pwd)"
RELEASE_VERSION="${3:-dev}"

MSYSTEM_CUR="${MSYSTEM:-UCRT64}"
MINGW_PREFIX="${MINGW_PREFIX:-/ucrt64}"
PYTHON_EMBED_VER="3.12.10"

case "$MSYSTEM_CUR" in
    CLANGARM64)
        WIN_ARCH="arm64"
        PYTHON_EMBED_URL="https://www.python.org/ftp/python/${PYTHON_EMBED_VER}/python-${PYTHON_EMBED_VER}-embed-arm64.zip"
        PYTHON_EMBED_SHA256="3065efc3d382d1cda66757ac71ade11904fa6e350f5a97eb74811acd71ba5532"
        ;;
    UCRT64|MINGW64|CLANG64)
        WIN_ARCH="x64"
        PYTHON_EMBED_URL="https://www.python.org/ftp/python/${PYTHON_EMBED_VER}/python-${PYTHON_EMBED_VER}-embed-amd64.zip"
        PYTHON_EMBED_SHA256="4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3"
        ;;
    *)
        echo "ERROR: Unsupported MSYS2 environment: $MSYSTEM_CUR (expected UCRT64 or CLANGARM64)" >&2
        exit 1
        ;;
esac

WORK_DIR="${WORK_DIR:-$(mktemp -d)}"
BUILD_DIR="$WORK_DIR/build"
BUNDLE_NAME="KAWAI-LLK2-Remastered-${RELEASE_VERSION}-windows-${WIN_ARCH}"
STAGE_DIR="$WORK_DIR/stage/$BUNDLE_NAME"
PY_CACHE="${PYTHON_EMBED_CACHE:-$WORK_DIR/python-embed-${WIN_ARCH}.zip}"

mkdir -p "$BUILD_DIR" "$STAGE_DIR" "$OUT_DIR"

echo "=== [1/6] Configuring & building llk2-qt.exe + llk2-launcher.exe ($MSYSTEM_CUR / windows-${WIN_ARCH}, Release) ==="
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

echo "=== [3/6] Staging standalone Windows bundle ($BUNDLE_NAME) ==="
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

echo "=== [4/6] Deploying Qt 6 plugins & transitive $MSYSTEM_CUR runtime DLLs ==="
windeployqt6 --no-translations --no-opengl-sw --release \
    "$STAGE_DIR/llk2-qt.exe" \
    "$STAGE_DIR/llk2-launcher.exe"

# Ensure offscreen QPA plugin is available for headless smoke testing
if [ -f "${MINGW_PREFIX}/share/qt6/plugins/platforms/qoffscreen.dll" ] && [ ! -f "$STAGE_DIR/platforms/qoffscreen.dll" ]; then
    mkdir -p "$STAGE_DIR/platforms"
    cp "${MINGW_PREFIX}/share/qt6/plugins/platforms/qoffscreen.dll" "$STAGE_DIR/platforms/"
fi

# Architecture-agnostic transitive DLL collector using llvm-objdump / objdump PE import tables.
# Works reliably on both UCRT64 (x64) and CLANGARM64 (arm64), unlike MSYS2 /usr/bin/ldd.
OBJDUMP_BIN="$(command -v llvm-objdump 2>/dev/null || command -v objdump 2>/dev/null || true)"
if [ -z "$OBJDUMP_BIN" ]; then
    echo "ERROR: Neither llvm-objdump nor objdump found in PATH!" >&2
    exit 1
fi

python3 - "$STAGE_DIR" "${MINGW_PREFIX}/bin" "$OBJDUMP_BIN" <<'PYEOF'
import os, re, shutil, subprocess, sys
from collections import deque

stage_dir, mingw_bin, objdump_bin = sys.argv[1], sys.argv[2], sys.argv[3]
dll_re = re.compile(r"DLL Name:\s*(\S+)", re.IGNORECASE)

# Build case-insensitive map of available MSYS2 runtime DLLs
avail = {}
for fn in os.listdir(mingw_bin):
    if fn.lower().endswith(".dll"):
        avail[fn.lower()] = os.path.join(mingw_bin, fn)

# Seed queue with all staged .exe and .dll files (including Qt plugins in subdirs)
queue = deque()
seen = set()
for root, _, files in os.walk(stage_dir):
    for fn in files:
        if fn.lower().endswith((".exe", ".dll")):
            p = os.path.join(root, fn)
            norm = os.path.normcase(os.path.abspath(p))
            if norm not in seen:
                seen.add(norm)
                queue.append(p)

copied = 0
while queue:
    cur = queue.popleft()
    out = subprocess.check_output([objdump_bin, "-p", cur], text=True, errors="replace")
    for dll in dll_re.findall(out):
        key = dll.lower()
        src = avail.get(key)
        if not src:
            continue
        dst = os.path.join(stage_dir, os.path.basename(src))
        if not os.path.exists(dst):
            shutil.copy2(src, dst)
            copied += 1
        norm = os.path.normcase(os.path.abspath(dst))
        if norm not in seen:
            seen.add(norm)
            queue.append(dst)

print(f"Copied {copied} transitive runtime DLL(s) from {mingw_bin}")
PYEOF

echo "=== [5/6] Bundling official Python ${PYTHON_EMBED_VER} (${WIN_ARCH}) Embeddable Package ==="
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

# Hide MSYS2 bin dir and system Python completely to verify 100% self-contained portability
env -i \
    SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" \
    WINDIR="${WINDIR:-C:\\Windows}" \
    TEMP="${TEMP:-C:\\Windows\\Temp}" \
    TMP="${TMP:-C:\\Windows\\Temp}" \
    PATH="/c/Windows/System32:/c/Windows" \
    "$STAGE_DIR/python/python.exe" "$STAGE_WIN\\tools\\extract_assets.py" --help >/dev/null

echo "[PASS] Bundled embeddable Python (${WIN_ARCH}) + extract_assets.py verified under clean PATH"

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

echo "[PASS] llk2-launcher.exe (${WIN_ARCH}) --smoke-test verified under clean PATH"

# Also prove the Windows loader loads every DLL of llk2-qt.exe under clean PATH
# (without copyrighted assets, llk2-qt --smoke-test enters main() and exits 1 with
# "[llk2-qt] Failed to load assets:", whereas a missing DLL fails before main() with 127/53).
set +e
QT_OUT="$(env -i \
    SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" \
    WINDIR="${WINDIR:-C:\\Windows}" \
    TEMP="${TEMP:-C:\\Windows\\Temp}" \
    TMP="${TMP:-C:\\Windows\\Temp}" \
    APPDATA="$SMOKE_WIN" \
    USERPROFILE="$SMOKE_WIN" \
    QT_QPA_PLATFORM="offscreen" \
    SDL_AUDIODRIVER="dummy" \
    PATH="/c/Windows/System32:/c/Windows" \
    "$STAGE_DIR/llk2-qt.exe" --data-dir "$SMOKE_WIN" --smoke-test 2>&1)"
QT_RC=$?
set -e
if [ "$QT_RC" -eq 0 ] || echo "$QT_OUT" | grep -q "Failed to load assets"; then
    echo "[PASS] llk2-qt.exe (${WIN_ARCH}) DLL loader verified under clean PATH (rc=$QT_RC)"
else
    echo "ERROR: llk2-qt.exe failed unexpectedly under clean PATH (rc=$QT_RC): $QT_OUT" >&2
    exit 1
fi

# Double-check zero MSYS2 runtime DLLs remain uncopied in $STAGE_DIR
python3 - "$STAGE_DIR" "${MINGW_PREFIX}/bin" "$OBJDUMP_BIN" <<'PYEOF'
import os, re, subprocess, sys
stage_dir, mingw_bin, objdump_bin = sys.argv[1], sys.argv[2], sys.argv[3]
dll_re = re.compile(r"DLL Name:\s*(\S+)", re.IGNORECASE)
mingw_dlls = {fn.lower() for fn in os.listdir(mingw_bin) if fn.lower().endswith(".dll")}
staged_dlls = {fn.lower() for fn in os.listdir(stage_dir) if fn.lower().endswith(".dll")}
missing = set()
for root, _, files in os.walk(stage_dir):
    for fn in files:
        if fn.lower().endswith((".exe", ".dll")):
            out = subprocess.check_output([objdump_bin, "-p", os.path.join(root, fn)], text=True, errors="replace")
            for dll in dll_re.findall(out):
                k = dll.lower()
                if k in mingw_dlls and k not in staged_dlls:
                    missing.add(dll)
if missing:
    print("ERROR: Missing MSYS2 runtime DLL(s):", sorted(missing), file=sys.stderr)
    sys.exit(1)
print("[PASS] Verified 0 missing MSYS2 runtime DLLs across all staged binaries")
PYEOF
rm -rf "$SMOKE_DIR"

ZIP_PATH="$OUT_DIR/${BUNDLE_NAME}.zip"
rm -f "$ZIP_PATH"
(
    cd "$WORK_DIR/stage"
    zip -r -9 "$ZIP_PATH" "$BUNDLE_NAME" >/dev/null
)

ls -lh "$ZIP_PATH"
echo "=== Windows release zip ready: $ZIP_PATH ==="
