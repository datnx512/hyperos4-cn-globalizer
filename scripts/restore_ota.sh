#!/usr/bin/env sh
# ==============================================================================
# HyperOS 4 — Restore System OTA Updates
# Works via: ADB (from PC), Root shell, or Shizuku (rish) on Android.
# ==============================================================================

run_android() {
  _cmd="$1"
  if [ -x /system/bin/pm ] && [ "$(id -u 2>/dev/null)" = "0" -o "$(id -u 2>/dev/null)" = "2000" ]; then
    /system/bin/sh -c "export PATH=/system/bin:/system/xbin; $_cmd"
  elif command -v rish >/dev/null 2>&1; then
    rish -c "export PATH=/system/bin:/system/xbin; $_cmd"
  elif command -v adb >/dev/null 2>&1; then
    adb shell "$_cmd"
  else
    echo "ERROR: Run inside Android root/ADB shell, with Shizuku (rish), or from a PC with adb." >&2
    exit 1
  fi
}

echo "=== Restoring HyperOS System OTA Updates ==="
run_android "pm install-existing --user 0 com.android.updater"
run_android "pm enable --user 0 com.android.updater" >/dev/null 2>&1
run_android "settings put global ota_disable_automatic_update 0"
run_android "settings put system miui_updater_enable 1"
run_android "settings put secure miui_updater_enable 1"
run_android "settings put system auto_update 1"

echo "OTA Updater restored."
