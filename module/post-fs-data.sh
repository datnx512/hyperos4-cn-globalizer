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

# 2. Bind-mount dynamically patched libhyper_os_system_public.so (Google Discover & Home Search Bar)
if [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ]; then
  SRC3="$MODDIR/files/libhyper_os_system_public.so"
  TGT3="/system_ext/lib64/libhyper_os_system_public.so"
  if [ -f "$SRC3" ] && [ -f "$TGT3" ]; then
    chmod 0644 "$SRC3"
    chcon u:object_r:system_lib_file:s0 "$SRC3" 2>/dev/null
    if ! grep -q "$TGT3" /proc/mounts 2>/dev/null; then
      mount --bind "$SRC3" "$TGT3"
    fi
  fi

  if [ -n "$RESETPROP" ]; then
    "$RESETPROP" ro.com.miui.rsa tier1
    "$RESETPROP" ro.com.miui.rsa.search tier1
    "$RESETPROP" ro.com.miui.rsa.feature tier1
  fi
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
