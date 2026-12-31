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
