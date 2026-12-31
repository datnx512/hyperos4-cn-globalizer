#!/usr/bin/env bash
# ==============================================================================
# Build flashable KernelSU / Magisk ZIP for HyperOS 4 CN Globalizer
# Usage: bash build.sh
# ==============================================================================
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
MOD_DIR="$ROOT_DIR/module"
DIST_DIR="$ROOT_DIR/dist"

if [ ! -f "$MOD_DIR/module.prop" ]; then
  echo "ERROR: module/module.prop not found!" >&2
  exit 1
fi

VERSION=$(grep '^version=' "$MOD_DIR/module.prop" | head -n 1 | cut -d'=' -f2 | tr -d '\r')
MOD_ID=$(grep '^id=' "$MOD_DIR/module.prop" | head -n 1 | cut -d'=' -f2 | tr -d '\r')
OUT_NAME="hyperos4-cn-globalizer-${VERSION}.zip"
OUT_ZIP="$DIST_DIR/$OUT_NAME"

mkdir -p "$DIST_DIR"
rm -f "$OUT_ZIP" "${OUT_ZIP}.sha256"

# Safety audit: never allow proprietary binaries (.so/.apk) or temp state inside release ZIP
FORBIDDEN=$(find "$MOD_DIR" -type f \( -name '*.so' -o -name '*.apk' -o -name '*.orig' -o -name '*.bak' -o -name '.*_done' \) || true)
if [ -n "$FORBIDDEN" ]; then
  echo "ERROR: Refusing to package forbidden/temporary files in module/:" >&2
  echo "$FORBIDDEN" >&2
  exit 1
fi

# Package deterministically using Python zipfile with explicit Unix file modes
python3 - "$MOD_DIR" "$OUT_ZIP" <<'PYEOF'
import os
import sys
import zipfile

mod_dir = sys.argv[1]
out_zip = sys.argv[2]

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
