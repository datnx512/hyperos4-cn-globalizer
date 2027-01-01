#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - action.sh
# Runs directly from the "Action" button in KernelSU Manager.
# Re-applies live config.prop settings and prints a diagnostic health report.
# ==============================================================================
export PATH="/system/bin:/system/xbin:/vendor/bin"
MODDIR="${0%/*}"

echo "========================================================"
echo "  HyperOS 4 CN Globalizer — Live Status & Re-Apply"
echo "========================================================"

# Re-apply service.sh immediately (skips boot wait)
if [ -f "$MODDIR/service.sh" ]; then
  echo "- Applying config.prop settings..."
  sh "$MODDIR/service.sh" --now
fi

echo ""
echo "--- System Feature Flags ---"
if pm list features 2>/dev/null | grep -q "cn.google.services"; then
  echo "[FAIL] cn.google.services is STILL present (reboot required?)"
else
  echo "[ OK ] cn.google.services removed"
fi

if pm list features 2>/dev/null | grep -q "android.software.contextualsearch"; then
  echo "[ OK ] android.software.contextualsearch active"
else
  echo "[WARN] android.software.contextualsearch missing"
fi

echo ""
echo "--- Systemless Mounts & Native Hook ---"
if grep -q " /system_ext/lib64 overlay " /proc/mounts 2>/dev/null; then
  echo "[ OK ] /system_ext/lib64 RO overlay active (Ask Gemini + Discover)"
elif grep -q "/system_ext/lib64/libhyper_os_system_public.so" /proc/mounts 2>/dev/null; then
  echo "[ OK ] libhyper_os_system_public.so patched & bind-mounted"
else
  echo "[WARN] libhyper_os_system_public.so not mounted"
fi
HOME_PID=$(pidof com.miui.home 2>/dev/null | awk '{print $1}')
if [ -n "$HOME_PID" ] && grep -q "libhyperos_gemini_hook.so" "/proc/$HOME_PID/maps" 2>/dev/null; then
  echo "[ OK ] Ask Gemini hook active in com.miui.home (PID $HOME_PID)"
else
  echo "[INFO] Ask Gemini hook not loaded in com.miui.home (reboot required or disabled)"
fi
echo "  ask_gemini_mode        = $(getprop ro.hyperos.ask_gemini_mode)"
SWIPE_APP=$(getprop ro.hyperos.swipe_up_search)
if [ -n "$SWIPE_APP" ]; then
  SWIPE_PKG="${SWIPE_APP%%/*}"
  if pm path --user 0 "$SWIPE_PKG" >/dev/null 2>&1; then
    echo "[ OK ] swipe_up_search        = $SWIPE_APP (installed)"
  else
    echo "[INFO] swipe_up_search        = $SWIPE_APP (not installed yet -> Google fallback)"
  fi
else
  echo "  swipe_up_search        = default (Google Search)"
fi
echo "  ro.com.miui.rsa        = $(getprop ro.com.miui.rsa)"
echo "  ro.product.mod_device  = $(getprop ro.product.mod_device)"

echo ""
echo "--- Gemini Live & Assistant ---"
ROLE=$(cmd role get-role-holders --user 0 android.app.role.ASSISTANT 2>/dev/null | tr '\n' ' ')
echo "  ASSISTANT role         = ${ROLE:-none}"
if dumpsys voiceinteraction 2>/dev/null | grep -q "mBound=true"; then
  echo "[ OK ] VoiceInteractionService mBound=true"
else
  echo "[WARN] VoiceInteractionService not bound yet"
fi

echo ""
echo "--- Native Circle to Search ---"
if [ -f "/vendor/overlay/HyperOSContextualSearchOverlay.apk" ]; then
  echo "[ OK ] /vendor/overlay ContextualSearch RRO mounted"
else
  echo "[WARN] ContextualSearch RRO not mounted (reboot required?)"
fi
CTS_CFG=$(cmd overlay lookup android android:string/config_defaultContextualSearchPackageName 2>/dev/null | tr -d '\r\n')
echo "  default_cts_pkg        = ${CTS_CFG:-<empty - reboot required>}"
if service check contextual_search 2>/dev/null | grep -q ": found$"; then
  echo "[ OK ] contextual_search system service active"
else
  echo "[WARN] contextual_search system service missing (reboot required)"
fi
PIDFILE="/data/local/tmp/hyperos4_cts_keeper.pid"
if [ -f "$PIDFILE" ] && [ -d "/proc/$(cat "$PIDFILE" 2>/dev/null)" ]; then
  echo "[ OK ] cts_keeper running (PID $(cat "$PIDFILE"))"
else
  echo "[WARN] cts_keeper not running"
fi
echo "  NavLongPress           = $(settings get secure NavLongPress 2>/dev/null)"
echo "  long_press_power_key   = $(settings get system long_press_power_key 2>/dev/null)"

echo ""
echo "--- Google Discover (-1 Screen) & Ask Gemini Pill ---"
echo "  personal_assistant     = $(settings get system switch_personal_assistant 2>/dev/null)"
echo "  home_screen_search_bar = $(settings get system key_home_screen_search_bar 2>/dev/null)"

echo ""
echo "--- Xiaomi HyperIsland Upgrade & Live Updates ---"
if [ -f "/vendor/overlay/HyperOSIslandPluginOverlay.apk" ]; then
  echo "[ OK ] /vendor/overlay HyperIsland Plugin RRO mounted"
else
  echo "[WARN] HyperIsland Plugin RRO not mounted (reboot required or disabled)"
fi
if [ -f "/vendor/overlay/HyperOSIslandSystemUIOverlay.apk" ]; then
  echo "[ OK ] /vendor/overlay HyperIsland SystemUI RRO mounted"
else
  echo "[WARN] HyperIsland SystemUI RRO not mounted (reboot required or disabled)"
fi
if cmd overlay list 2>/dev/null | grep -q "\[x\] com.hyperos4.cn.globalizer.island.plugin.overlay"; then
  echo "[ OK ] RRO active: com.hyperos4.cn.globalizer.island.plugin.overlay"
fi
if cmd overlay list 2>/dev/null | grep -q "\[x\] com.hyperos4.cn.globalizer.island.systemui.overlay"; then
  echo "[ OK ] RRO active: com.hyperos4.cn.globalizer.island.systemui.overlay"
fi
echo "  island_feature         = $(getprop persist.sys.feature.island) (anim=$(getprop persist.sys.feature.island.animation), shader=$(getprop persist.sys.feature.island.shader))"
echo "  island_glow_shader     = $(getprop debug.shader.island_glow.supported) | debug_overhead=$(getprop feature.island.debug)"
echo "  media_timeout_ms       = $(getprop debug.sysui.miui.media.notif.timeout)"
echo "  island_bridge_mode     = $(getprop ro.hyperos.island_bridge_mode)"
PROMO_COUNT=$(cmd appops query-op POST_PROMOTED_NOTIFICATIONS allow 2>/dev/null | grep -c '[^[:space:]]' || echo 0)
echo "  live_updates_granted   = ${PROMO_COUNT} app(s)"
if pm path --user 0 com.d4viddf.hyperbridge >/dev/null 2>&1; then
  echo "[INFO] HyperBridge (com.d4viddf.hyperbridge) installed & whitelisted"
fi
if pm path --user 0 com.hyperos4.cn.globalizer.islandbridge >/dev/null 2>&1; then
  if settings get secure enabled_notification_listeners 2>/dev/null | grep -q "com.hyperos4.cn.globalizer.islandbridge"; then
    echo "[ OK ] Built-in HyperIsland Bridge listener enabled"
  else
    echo "[INFO] Built-in HyperIsland Bridge installed (listener inactive per mode)"
  fi
else
  echo "[INFO] Built-in HyperIsland Bridge not mounted"
fi
echo "========================================================"
