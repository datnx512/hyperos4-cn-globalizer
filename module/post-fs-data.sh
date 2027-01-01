#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - post-fs-data.sh
# Systemless bind mounts (works on KernelSU 1.x/2.x/3.x with ZERO metamodule)
# ==============================================================================
MODDIR="${0%/*}"

# Default config values
ENABLE_GEMINI_LIVE=1
ENABLE_CIRCLE_TO_SEARCH=1
ENABLE_GOOGLE_HOME_DISCOVER=1
ENABLE_ASK_GEMINI=1
ASK_GEMINI_MODE=overlay
SWIPE_UP_SEARCH_APP="rk.android.app.pixelsearch"
ENABLE_HYPERISLAND_UPGRADE=1
ENABLE_HYPERISLAND_RRO=1
ENABLE_HYPERISLAND_LIVE_UPDATES=1
HYPERISLAND_GLOW_SHADER=0
HYPERISLAND_REDUCE_DEBUG_OVERHEAD=0
HYPERISLAND_MEDIA_TIMEOUT_MS=0
ISLAND_BRIDGE_MODE=auto
ISLAND_BRIDGE_APPS=""
ENABLE_MOD_DEVICE_GLOBAL=0

[ -f "$MODDIR/config.prop" ] && . "$MODDIR/config.prop"

# Locate resetprop binary (KernelSU / Magisk / APatch)
RESETPROP=""
for cand in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /data/adb/ap/bin/resetprop; do
  if [ -x "$cand" ]; then
    RESETPROP="$cand"
    break
  fi
done

# 1. Replace /product/etc/permissions/cn.google.services.xml & /odm/etc/permissions/com.gnss.bds_preference.xml
#    Required for both Gemini Live and Native Circle to Search
if [ "$ENABLE_GEMINI_LIVE" = "1" ] || [ "$ENABLE_CIRCLE_TO_SEARCH" = "1" ]; then
  SRC1="$MODDIR/files/cn.google.services.xml"
  TGT1="/product/etc/permissions/cn.google.services.xml"
  if [ -f "$SRC1" ] && [ -f "$TGT1" ]; then
    chmod 0644 "$SRC1"
    chcon u:object_r:system_file:s0 "$SRC1" 2>/dev/null
    if grep -q "cn.google.services" "$TGT1" 2>/dev/null; then
      mount --bind "$SRC1" "$TGT1"
    fi
  fi

  SRC2="$MODDIR/files/com.gnss.bds_preference.xml"
  TGT2="/odm/etc/permissions/com.gnss.bds_preference.xml"
  if [ -f "$SRC2" ] && [ -f "$TGT2" ]; then
    chmod 0644 "$SRC2"
    chcon u:object_r:vendor_configs_file:s0 "$SRC2" 2>/dev/null
    if grep -q "cn.google.services" "$TGT2" 2>/dev/null; then
      mount --bind "$SRC2" "$TGT2"
    fi
  fi
fi

# 1.5. Mount static RRO overlays in /vendor/overlay (plain EROFS on HyperOS 4; /product/overlay
#      is already a Xiaomi mi_ext/mi_product overlayfs so stacking on /vendor/overlay avoids
#      nested-overlayfs EINVAL while keeping zero resource conflicts with /product/overlay).
RRO_APK="$MODDIR/files/HyperOSContextualSearchOverlay.apk"
ISLAND_PLUGIN_RRO="$MODDIR/files/HyperOSIslandPluginOverlay.apk"
ISLAND_SYSUI_RRO="$MODDIR/files/HyperOSIslandSystemUIOverlay.apk"
NEED_VENDOR_OVL=0
if [ "$ENABLE_CIRCLE_TO_SEARCH" = "1" ] && [ -f "$RRO_APK" ]; then
  NEED_VENDOR_OVL=1
fi
if [ "$ENABLE_HYPERISLAND_UPGRADE" = "1" ] && [ "$ENABLE_HYPERISLAND_RRO" = "1" ] && \
   { [ -f "$ISLAND_PLUGIN_RRO" ] || [ -f "$ISLAND_SYSUI_RRO" ]; }; then
  NEED_VENDOR_OVL=1
fi

if [ "$NEED_VENDOR_OVL" = "1" ] && [ -d "/vendor/overlay" ]; then
  OVL_VEND="$MODDIR/overlay_vendor"
  mkdir -p "$OVL_VEND"
  umount -l "$OVL_VEND" 2>/dev/null || true
  if mount -t tmpfs -o mode=0755,size=1m tmpfs "$OVL_VEND" 2>/dev/null; then
    if [ "$ENABLE_CIRCLE_TO_SEARCH" = "1" ] && [ -f "$RRO_APK" ]; then
      cp -f "$RRO_APK" "$OVL_VEND/HyperOSContextualSearchOverlay.apk"
    fi
    if [ "$ENABLE_HYPERISLAND_UPGRADE" = "1" ] && [ "$ENABLE_HYPERISLAND_RRO" = "1" ]; then
      [ -f "$ISLAND_PLUGIN_RRO" ] && cp -f "$ISLAND_PLUGIN_RRO" "$OVL_VEND/HyperOSIslandPluginOverlay.apk"
      [ -f "$ISLAND_SYSUI_RRO" ] && cp -f "$ISLAND_SYSUI_RRO" "$OVL_VEND/HyperOSIslandSystemUIOverlay.apk"
    fi
    chmod 0755 "$OVL_VEND"
    chmod 0644 "$OVL_VEND"/*.apk 2>/dev/null
    chcon u:object_r:vendor_overlay_file:s0 "$OVL_VEND" "$OVL_VEND"/*.apk 2>/dev/null
    if ! mount -t overlay -o "ro,lowerdir=${OVL_VEND}:/vendor/overlay" overlay /vendor/overlay 2>/dev/null; then
      umount -l "$OVL_VEND" 2>/dev/null || true
    fi
  fi
fi

# 1.6. Safe custom bridge config props (never touch system persist/debug/shader props at early boot)
if [ "$ENABLE_HYPERISLAND_UPGRADE" = "1" ] && [ -n "$RESETPROP" ]; then
  "$RESETPROP" ro.hyperos.island_bridge_mode "${ISLAND_BRIDGE_MODE:-auto}"
  "$RESETPROP" ro.hyperos.island_bridge_apps "${ISLAND_BRIDGE_APPS}"
fi

# 2. Mount patched libhyper_os_system_public.so (+ native MiuiHome hook via RO overlay)
OVERLAY_MOUNTED=0
SRC3_BASE="$MODDIR/files/libhyper_os_system_public.so"
SRC3_HOOK="$MODDIR/files/libhyper_os_system_public_gemini.so"
HOOK_SO="$MODDIR/files/libhyperos_gemini_hook.so"
TGT3="/system_ext/lib64/libhyper_os_system_public.so"

if { [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ] || [ "$ENABLE_ASK_GEMINI" = "1" ] || [ -n "$SWIPE_UP_SEARCH_APP" ]; } && \
   [ -f "$SRC3_HOOK" ] && [ -f "$HOOK_SO" ] && [ -f "$TGT3" ]; then
  # Android /data (f2fs casefold) cannot be used directly as overlayfs lowerdir;
  # stage the two tiny (~120KB) libraries on a 2MB tmpfs first.
  OVL_DIR="$MODDIR/overlay_lib64"
  mkdir -p "$OVL_DIR"
  umount -l "$OVL_DIR" 2>/dev/null || true
  if mount -t tmpfs -o mode=0755,size=2m tmpfs "$OVL_DIR" 2>/dev/null; then
    cp -f "$SRC3_HOOK" "$OVL_DIR/libhyper_os_system_public.so"
    cp -f "$HOOK_SO" "$OVL_DIR/libhyperos_gemini_hook.so"
    chmod 0755 "$OVL_DIR"
    chmod 0644 "$OVL_DIR/libhyper_os_system_public.so" "$OVL_DIR/libhyperos_gemini_hook.so"
    chcon u:object_r:system_lib_file:s0 "$OVL_DIR" "$OVL_DIR/libhyper_os_system_public.so" "$OVL_DIR/libhyperos_gemini_hook.so" 2>/dev/null

    if mount -t overlay -o "ro,lowerdir=${OVL_DIR}:/system_ext/lib64" overlay /system_ext/lib64 2>/dev/null; then
      OVERLAY_MOUNTED=1
    else
      umount -l "$OVL_DIR" 2>/dev/null || true
    fi
  fi

  if [ -n "$RESETPROP" ]; then
    "$RESETPROP" ro.hyperos.home_discover "${ENABLE_GOOGLE_HOME_DISCOVER:-1}"
    "$RESETPROP" ro.hyperos.ask_gemini_enable "${ENABLE_ASK_GEMINI:-1}"
    "$RESETPROP" ro.hyperos.ask_gemini_mode "${ASK_GEMINI_MODE:-overlay}"
    "$RESETPROP" ro.hyperos.swipe_up_search "${SWIPE_UP_SEARCH_APP}"
  fi
fi

# Fallback (or when hook library is missing): plain single-file bind mount for Google Discover
if [ "$OVERLAY_MOUNTED" -eq 0 ] && [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ]; then
  if [ -f "$SRC3_BASE" ] && [ -f "$TGT3" ]; then
    chmod 0644 "$SRC3_BASE"
    chcon u:object_r:system_lib_file:s0 "$SRC3_BASE" 2>/dev/null
    if ! grep -q "$TGT3" /proc/mounts 2>/dev/null; then
      mount --bind "$SRC3_BASE" "$TGT3"
    fi
  fi
fi

if [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ] && [ -n "$RESETPROP" ]; then
  "$RESETPROP" ro.com.miui.rsa tier1
  "$RESETPROP" ro.com.miui.rsa.search tier1
  "$RESETPROP" ro.com.miui.rsa.feature tier1
fi

# 3. [OPTIONAL / ADVANCED] Spoof ro.product.mod_device -> <device>_global for Flutter bottom search bar UI
if [ "$ENABLE_MOD_DEVICE_GLOBAL" = "1" ] && [ -n "$RESETPROP" ]; then
  CUR_MOD=$(getprop ro.product.mod_device)
  BASE_DEV=$(getprop ro.product.device)
  if [ -n "$BASE_DEV" ]; then
    case "$CUR_MOD" in
      *_global) ;;
      *)
        "$RESETPROP" ro.product.mod_device "${BASE_DEV}_global"
        ;;
    esac
  fi
fi
