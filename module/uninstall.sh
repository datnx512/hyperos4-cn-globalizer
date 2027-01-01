#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - uninstall.sh
# Cleanly stops cts_keeper and restores modified HyperOS settings on uninstall.
# ==============================================================================
export PATH="/system/bin:/system/xbin:/vendor/bin"

# 1. Stop cts_keeper daemon and clean up PID file
PIDFILE="/data/local/tmp/hyperos4_cts_keeper.pid"
if [ -f "$PIDFILE" ]; then
  PID=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$PID" ] && [ -d "/proc/$PID" ] && grep -q "cts_keeper" "/proc/$PID/cmdline" 2>/dev/null; then
    kill "$PID" 2>/dev/null
  fi
  rm -f "$PIDFILE"
fi

# 2. Clear temporary ContextualSearch override
cmd contextual_search set temporary-package >/dev/null 2>&1

# 3. Restore default HyperOS launcher / navigation keys
settings delete secure NavLongPress >/dev/null 2>&1
settings put system long_press_power_key launch_voice_assistant >/dev/null 2>&1
settings put system long_press_home_key none >/dev/null 2>&1
settings put system switch_personal_assistant personal_assistant_miui >/dev/null 2>&1
settings put secure switch_personal_assistant personal_assistant_miui >/dev/null 2>&1

# 4. Remove built-in HyperIsland Bridge from enabled_notification_listeners (preserve others)
BRIDGE_COMP="com.hyperos4.cn.globalizer.islandbridge/com.hyperos4.cn.globalizer.islandbridge.IslandBridgeService"
CUR_LISTENERS=$(settings get secure enabled_notification_listeners 2>/dev/null | tr -d '\r\n')
case ":$CUR_LISTENERS:" in
  *":$BRIDGE_COMP:"*)
    NEW_LISTENERS=""
    OLD_IFS="$IFS"
    IFS=':'
    for item in $CUR_LISTENERS; do
      [ -z "$item" ] && continue
      [ "$item" = "$BRIDGE_COMP" ] && continue
      if [ -z "$NEW_LISTENERS" ]; then
        NEW_LISTENERS="$item"
      else
        NEW_LISTENERS="${NEW_LISTENERS}:${item}"
      fi
    done
    IFS="$OLD_IFS"
    settings put secure enabled_notification_listeners "$NEW_LISTENERS" >/dev/null 2>&1
    ;;
esac
cmd notification disallow_listener "$BRIDGE_COMP" >/dev/null 2>&1
pm uninstall --user 0 com.hyperos4.cn.globalizer.islandbridge >/dev/null 2>&1 || true
