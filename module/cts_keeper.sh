#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - cts_keeper.sh
# Lightweight ContextualSearch keeper for Android 17+ native Circle to Search.
# Uses CLOCK_MONOTONIC sleep (pauses during deep sleep -> 0% standby drain).
# ==============================================================================
export PATH="/system/bin:/system/xbin:/vendor/bin"
PIDFILE="/data/local/tmp/hyperos4_cts_keeper.pid"

# Stop any previous instance cleanly
if [ -f "$PIDFILE" ]; then
  OLD_PID=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$OLD_PID" ] && [ -d "/proc/$OLD_PID" ] && grep -q "cts_keeper" "/proc/$OLD_PID/cmdline" 2>/dev/null; then
    kill "$OLD_PID" 2>/dev/null
    sleep 1
  fi
fi
echo "$$" > "$PIDFILE"

# Refresh temporary ContextualSearch package every 95s (TTL = 120s)
while true; do
  cmd contextual_search set temporary-package com.google.android.googlequicksearchbox 120000 >/dev/null 2>&1
  sleep 95
done
