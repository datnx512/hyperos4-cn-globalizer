#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - KernelSU / Magisk Module Installer (customize.sh)
# ==============================================================================
SKIPUNZIP=0

ui_print "========================================================"
ui_print "  HyperOS 4 CN Globalizer (v1.0.0)"
ui_print "  Gemini Live + Circle to Search + Google Discover"
ui_print "========================================================"

# 1. Verify ARM64 architecture
if [ "$ARCH" != "arm64" ]; then
  abort "! Unsupported architecture: $ARCH (ARM64 / aarch64 required)"
fi

DEVICE=$(getprop ro.product.device)
HYPER_VER=$(getprop ro.mi.os.version.incremental)
SDK_VER=$(getprop ro.build.version.sdk)
ui_print "- Device: ${DEVICE:-unknown} | HyperOS: ${HYPER_VER:-unknown} | SDK: ${SDK_VER:-unknown}"

# 2. Preserve existing user config.prop across module upgrades
OLD_MOD="/data/adb/modules/hyperos4_cn_globalizer"
if [ -f "$OLD_MOD/config.prop" ]; then
  ui_print "- Preserving existing config.prop from previous installation"
  cp -f "$OLD_MOD/config.prop" "$MODPATH/config.prop"
fi

# 3. Dynamically patch /system_ext/lib64/libhyper_os_system_public.so on-device
#    (No proprietary Xiaomi binaries are shipped inside the module ZIP!)
SRC_LIB="/system_ext/lib64/libhyper_os_system_public.so"
OUT_LIB="$MODPATH/files/libhyper_os_system_public.so"
mkdir -p "$MODPATH/files"

if [ -f "$SRC_LIB" ]; then
  ui_print "- Dynamically patching libhyper_os_system_public.so (PAC+BTI safe)..."
  PATCH_LOG="$MODPATH/.patch.log"
  if sh "$MODPATH/patch_hyperos_lib.sh" "$SRC_LIB" "$OUT_LIB" >"$PATCH_LOG" 2>&1; then
    while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
    rm -f "$PATCH_LOG"
    ui_print "- ELF64 dynamic patch completed successfully!"
  else
    while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
    rm -f "$PATCH_LOG" "$OUT_LIB"
    ui_print "! Warning: Dynamic ELF patch failed; Gemini Live & CTS will still work."
  fi
else
  ui_print "! Note: $SRC_LIB not found (non-HyperOS 4 ROM?)."
  ui_print "  Gemini Live & Circle to Search unlocks will still be installed."
fi

# 4. Set executable permissions on scripts
set_perm_recursive "$MODPATH" 0 0 0755 0644
for s in post-fs-data.sh service.sh cts_keeper.sh action.sh uninstall.sh patch_hyperos_lib.sh; do
  [ -f "$MODPATH/$s" ] && set_perm "$MODPATH/$s" 0 0 0755
done

ui_print ""
ui_print "- Installation complete!"
ui_print "- Optional toggles (Debloat, OTA Blocker, mod_device) can be"
ui_print "  configured in: /data/adb/modules/hyperos4_cn_globalizer/config.prop"
ui_print "- Please REBOOT to activate all systemless mounts."
ui_print "========================================================"
