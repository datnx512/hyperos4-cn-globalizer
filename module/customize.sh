#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - KernelSU / Magisk Module Installer (customize.sh)
# ==============================================================================
SKIPUNZIP=0

ui_print "========================================================"
ui_print "  HyperOS 4 CN Globalizer (v1.3.0)"
ui_print "  Gemini Live + Ask Gemini + HyperIsland + CTS + Discover"
ui_print "========================================================"

# 1. Verify ARM64 architecture
if [ "$ARCH" != "arm64" ]; then
  abort "! Unsupported architecture: $ARCH (ARM64 / aarch64 required)"
fi

DEVICE=$(getprop ro.product.device)
HYPER_VER=$(getprop ro.mi.os.version.incremental)
SDK_VER=$(getprop ro.build.version.sdk)
ui_print "- Device: ${DEVICE:-unknown} | HyperOS: ${HYPER_VER:-unknown} | SDK: ${SDK_VER:-unknown}"

# 2. Preserve existing user config.prop across module upgrades (append newly added keys)
OLD_MOD="/data/adb/modules/hyperos4_cn_globalizer"
if [ -f "$OLD_MOD/config.prop" ]; then
  ui_print "- Preserving existing config.prop from previous installation"
  cp -f "$OLD_MOD/config.prop" "$MODPATH/config.prop"
  if ! grep -q "^ENABLE_ASK_GEMINI=" "$MODPATH/config.prop" 2>/dev/null; then
    printf '\n# Added in v1.1.0: Home Screen Ask Gemini Pill\nENABLE_ASK_GEMINI=1\nASK_GEMINI_MODE=overlay\n' >> "$MODPATH/config.prop"
  fi
  if ! grep -q "^SWIPE_UP_SEARCH_APP=" "$MODPATH/config.prop" 2>/dev/null; then
    printf '\n# Added in v1.2.0: Unified Swipe-Up Search (Google + Local)\nSWIPE_UP_SEARCH_APP=rk.android.app.pixelsearch\n' >> "$MODPATH/config.prop"
  fi
  if ! grep -q "^ENABLE_HYPERISLAND_UPGRADE=" "$MODPATH/config.prop" 2>/dev/null; then
    printf '\n# Added in v1.3.0: Xiaomi HyperIsland Upgrade & Live Updates\nENABLE_HYPERISLAND_UPGRADE=1\nENABLE_HYPERISLAND_RRO=1\nENABLE_HYPERISLAND_LIVE_UPDATES=1\nHYPERISLAND_GLOW_SHADER=0\nHYPERISLAND_REDUCE_DEBUG_OVERHEAD=0\nHYPERISLAND_MEDIA_TIMEOUT_MS=0\nISLAND_BRIDGE_MODE=auto\nISLAND_BRIDGE_APPS=\n' >> "$MODPATH/config.prop"
  elif ! grep -q "^ENABLE_HYPERISLAND_RRO=" "$MODPATH/config.prop" 2>/dev/null; then
    # Migrate early v1.3.0 test configs to bootloop-safe defaults
    sed -i 's/^HYPERISLAND_GLOW_SHADER=1$/HYPERISLAND_GLOW_SHADER=0/; s/^HYPERISLAND_REDUCE_DEBUG_OVERHEAD=1$/HYPERISLAND_REDUCE_DEBUG_OVERHEAD=0/; s/^HYPERISLAND_MEDIA_TIMEOUT_MS=600000$/HYPERISLAND_MEDIA_TIMEOUT_MS=0/' "$MODPATH/config.prop" 2>/dev/null
    printf 'ENABLE_HYPERISLAND_RRO=1\n' >> "$MODPATH/config.prop"
  fi
fi

# 3. Dynamically patch /system_ext/lib64/libhyper_os_system_public.so on-device
#    (No proprietary Xiaomi binaries are shipped inside the module ZIP!)
SRC_LIB="/system_ext/lib64/libhyper_os_system_public.so"
OUT_LIB="$MODPATH/files/libhyper_os_system_public.so"
OUT_LIB_HOOK="$MODPATH/files/libhyper_os_system_public_gemini.so"
HOOK_LIB="$MODPATH/files/libhyperos_gemini_hook.so"
mkdir -p "$MODPATH/files"

if [ -f "$SRC_LIB" ]; then
  ui_print "- Dynamically patching libhyper_os_system_public.so (PAC+BTI safe)..."
  PATCH_LOG="$MODPATH/.patch.log"
  if sh "$MODPATH/patch_hyperos_lib.sh" "$SRC_LIB" "$OUT_LIB" >"$PATCH_LOG" 2>&1; then
    while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
    rm -f "$PATCH_LOG"
    ui_print "- Base ELF64 dynamic patch completed successfully!"
  else
    while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
    rm -f "$PATCH_LOG" "$OUT_LIB"
    ui_print "! Warning: Dynamic ELF patch failed; Gemini Live & CTS will still work."
  fi

  if [ -f "$HOOK_LIB" ]; then
    ui_print "- Generating Ask Gemini hook-linked variant (DT_NEEDED injection)..."
    if sh "$MODPATH/patch_hyperos_lib.sh" "$SRC_LIB" "$OUT_LIB_HOOK" --inject-needed libhyperos_gemini_hook.so >"$PATCH_LOG" 2>&1; then
      while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
      rm -f "$PATCH_LOG"
      ui_print "- Ask Gemini hook linkage ready!"
    else
      while IFS= read -r line; do ui_print "  $line"; done < "$PATCH_LOG"
      rm -f "$PATCH_LOG" "$OUT_LIB_HOOK"
      ui_print "! Warning: Ask Gemini DT_NEEDED injection failed; falling back to base patch."
    fi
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
ui_print "- Optional toggles (Ask Gemini mode, Debloat, OTA, mod_device) can be"
ui_print "  configured in: /data/adb/modules/hyperos4_cn_globalizer/config.prop"
ui_print "- Please REBOOT to activate all systemless mounts."
ui_print "========================================================"
