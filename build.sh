#!/usr/bin/env bash
# ==============================================================================
# Build flashable KernelSU / Magisk ZIP for HyperOS 4 CN Globalizer
# Usage: bash build.sh
# ==============================================================================
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
MOD_DIR="$ROOT_DIR/module"
NATIVE_DIR="$ROOT_DIR/native"
DIST_DIR="$ROOT_DIR/dist"
BUILD_DIR="$DIST_DIR/build"

if [ ! -f "$MOD_DIR/module.prop" ]; then
  echo "ERROR: module/module.prop not found!" >&2
  exit 1
fi

VERSION=$(grep '^version=' "$MOD_DIR/module.prop" | head -n 1 | cut -d'=' -f2 | tr -d '\r')
MOD_ID=$(grep '^id=' "$MOD_DIR/module.prop" | head -n 1 | cut -d'=' -f2 | tr -d '\r')
OUT_NAME="hyperos4-cn-globalizer-${VERSION}.zip"
OUT_ZIP="$DIST_DIR/$OUT_NAME"

mkdir -p "$DIST_DIR" "$BUILD_DIR"
rm -f "$OUT_ZIP" "${OUT_ZIP}.sha256" "$BUILD_DIR/libhyperos_gemini_hook.so"

# Safety audit: never allow binaries (.so/.apk) or temp state inside module/
FORBIDDEN=$(find "$MOD_DIR" -type f \( -name '*.so' -o -name '*.apk' -o -name '*.orig' -o -name '*.bak' -o -name '.*_done' \) || true)
if [ -n "$FORBIDDEN" ]; then
  echo "ERROR: Refusing to package forbidden/temporary files in module/:" >&2
  echo "$FORBIDDEN" >&2
  exit 1
fi

# Build open-source ARM64 native Ask Gemini hook (if source present)
HOOK_SO=""
if [ -f "$NATIVE_DIR/ask_gemini_hook.c" ]; then
  echo "Generating Gemini sparkle icon header..."
  python3 "$NATIVE_DIR/gen_gemini_icons.py"

  CC_BIN="${CC_ANDROID:-}"
  EXTRA_CC_FLAGS=""
  if [ -z "$CC_BIN" ]; then
    for ndk in "${ANDROID_NDK_LATEST_HOME:-}" "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}"; do
      [ -n "$ndk" ] || continue
      for api in 35 34 33 31 30; do
        cand="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android${api}-clang"
        if [ -x "$cand" ]; then
          CC_BIN="$cand"
          break 2
        fi
      done
    done
  fi
  if [ -z "$CC_BIN" ] && [ "$(uname -m)" = "aarch64" ] && command -v clang >/dev/null 2>&1; then
    CC_BIN="$(command -v clang)"
    EXTRA_CC_FLAGS="--target=aarch64-linux-android35"
  fi

  if [ -z "$CC_BIN" ]; then
    echo "ERROR: No ARM64 Android clang compiler found (set CC_ANDROID or ANDROID_NDK_HOME)." >&2
    exit 1
  fi

  HOOK_SO="$BUILD_DIR/libhyperos_gemini_hook.so"
  echo "Compiling native/ask_gemini_hook.c with $CC_BIN..."
  "$CC_BIN" $EXTRA_CC_FLAGS \
    -shared -fPIC -O2 -Wall -Wextra -Werror \
    -march=armv8-a -mbranch-protection=standard -fvisibility=hidden \
    -Wl,-soname,libhyperos_gemini_hook.so \
    -Wl,--exclude-libs,ALL -Wl,--no-undefined \
    -Wl,-z,relro -Wl,-z,now -Wl,-z,max-page-size=16384 -Wl,-z,force-bti \
    -s "$NATIVE_DIR/ask_gemini_hook.c" -o "$HOOK_SO" -llog -ldl

  # Remove any host/Termux DT_RPATH (15) or DT_RUNPATH (29) entries from .dynamic
  python3 - "$HOOK_SO" <<'PYEOF'
import struct, sys

path = sys.argv[1]
data = bytearray(open(path, "rb").read())
e_shoff = struct.unpack_from("<Q", data, 40)[0]
e_shentsize, e_shnum = struct.unpack_from("<HH", data, 58)

for i in range(e_shnum):
    off = e_shoff + i * e_shentsize
    sh_type = struct.unpack_from("<I", data, off + 4)[0]
    if sh_type == 6:  # SHT_DYNAMIC
        dyn_off, dyn_sz = struct.unpack_from("<QQ", data, off + 24)
        entries = []
        removed = 0
        for p in range(dyn_off, dyn_off + dyn_sz, 16):
            tag, val = struct.unpack_from("<qQ", data, p)
            if tag == 0:
                break
            if tag in (15, 29):  # DT_RPATH, DT_RUNPATH
                removed += 1
                continue
            entries.append((tag, val))
        if removed:
            total_slots = dyn_sz // 16
            for idx in range(total_slots):
                p = dyn_off + idx * 16
                if idx < len(entries):
                    struct.pack_into("<qQ", data, p, entries[idx][0], entries[idx][1])
                else:
                    struct.pack_into("<qQ", data, p, 0, 0)
            open(path, "wb").write(data)
            print(f"Stripped {removed} DT_RPATH/DT_RUNPATH entry from {path}")
        break
PYEOF
fi

# Build open-source RRO overlay APKs (ContextualSearch + HyperIsland)
RRO_APK=""
ISLAND_PLUGIN_RRO=""
ISLAND_SYSUI_RRO=""
if [ -f "$ROOT_DIR/overlay/build_rro.py" ]; then
  RRO_APK="$BUILD_DIR/HyperOSContextualSearchOverlay.apk"
  rm -f "$RRO_APK"
  echo "Building open-source ContextualSearch RRO APK..."
  python3 "$ROOT_DIR/overlay/build_rro.py" "$RRO_APK"

  if [ -d "$ROOT_DIR/overlay/island_plugin" ]; then
    ISLAND_PLUGIN_RRO="$BUILD_DIR/HyperOSIslandPluginOverlay.apk"
    rm -f "$ISLAND_PLUGIN_RRO"
    echo "Building open-source HyperIsland Plugin RRO APK..."
    python3 "$ROOT_DIR/overlay/build_rro.py" --src-dir "$ROOT_DIR/overlay/island_plugin" "$ISLAND_PLUGIN_RRO"
  fi

  if [ -d "$ROOT_DIR/overlay/island_systemui" ]; then
    ISLAND_SYSUI_RRO="$BUILD_DIR/HyperOSIslandSystemUIOverlay.apk"
    rm -f "$ISLAND_SYSUI_RRO"
    echo "Building open-source HyperIsland SystemUI RRO APK..."
    python3 "$ROOT_DIR/overlay/build_rro.py" --src-dir "$ROOT_DIR/overlay/island_systemui" "$ISLAND_SYSUI_RRO"
  fi
fi

# Build open-source Universal Notification -> HyperIsland Bridge APK
BRIDGE_APK=""
if [ -f "$ROOT_DIR/bridge/build_bridge.py" ]; then
  BRIDGE_APK="$BUILD_DIR/HyperOSIslandBridge.apk"
  rm -f "$BRIDGE_APK"
  echo "Building open-source HyperIsland Bridge APK..."
  python3 "$ROOT_DIR/bridge/build_bridge.py" "$BRIDGE_APK"
fi

# Package deterministically using Python zipfile with explicit Unix file modes
python3 - "$MOD_DIR" "$OUT_ZIP" "$HOOK_SO" "${RRO_APK:-}" "${ISLAND_PLUGIN_RRO:-}" "${ISLAND_SYSUI_RRO:-}" "${BRIDGE_APK:-}" <<'PYEOF'
import os
import sys
import zipfile

mod_dir = sys.argv[1]
out_zip = sys.argv[2]
hook_so = sys.argv[3]
rro_apk = sys.argv[4] if len(sys.argv) > 4 else ""
island_plugin_rro = sys.argv[5] if len(sys.argv) > 5 else ""
island_sysui_rro = sys.argv[6] if len(sys.argv) > 6 else ""
bridge_apk = sys.argv[7] if len(sys.argv) > 7 else ""

exec_names = {
    "update-binary",
    "customize.sh",
    "post-fs-data.sh",
    "service.sh",
    "cts_keeper.sh",
    "action.sh",
    "uninstall.sh",
    "patch_hyperos_lib.sh",
}

entries = []
for root, dirs, files in os.walk(mod_dir):
    dirs.sort()
    files.sort()
    for fname in files:
        if fname.startswith("."):
            continue
        full = os.path.join(root, fname)
        rel = os.path.relpath(full, mod_dir).replace(os.sep, "/")
        entries.append((full, rel, fname))

extra_files = [
    (hook_so, "files/libhyperos_gemini_hook.so", "libhyperos_gemini_hook.so"),
    (rro_apk, "files/HyperOSContextualSearchOverlay.apk", "HyperOSContextualSearchOverlay.apk"),
    (island_plugin_rro, "files/HyperOSIslandPluginOverlay.apk", "HyperOSIslandPluginOverlay.apk"),
    (island_sysui_rro, "files/HyperOSIslandSystemUIOverlay.apk", "HyperOSIslandSystemUIOverlay.apk"),
    (bridge_apk, "files/HyperOSIslandBridge.apk", "HyperOSIslandBridge.apk"),
]
for src_path, rel_path, base_name in extra_files:
    if src_path and os.path.isfile(src_path):
        entries.append((src_path, rel_path, base_name))

with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for full, rel, fname in entries:
        data = open(full, "rb").read()
        zi = zipfile.ZipInfo(rel, date_time=(2026, 1, 1, 0, 0, 0))
        zi.compress_type = zipfile.ZIP_DEFLATED
        zi.create_system = 3  # Unix
        mode = 0o100755 if (fname in exec_names or fname.endswith(".sh")) else 0o100644
        zi.external_attr = mode << 16
        zf.writestr(zi, data)

print(f"Packaged {len(entries)} files -> {out_zip}")
PYEOF

# Generate SHA256 checksum
if command -v sha256sum >/dev/null 2>&1; then
  (cd "$DIST_DIR" && sha256sum "$OUT_NAME" > "${OUT_NAME}.sha256")
else
  python3 - "$OUT_ZIP" "$OUT_NAME" > "${OUT_ZIP}.sha256" <<'PYEOF'
import hashlib, sys
h = hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()
print(f"{h}  {sys.argv[2]}")
PYEOF
fi

echo "Build successful:"
ls -lh "$OUT_ZIP" "${OUT_ZIP}.sha256"
cat "${OUT_ZIP}.sha256"
