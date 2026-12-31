#!/usr/bin/env sh
# ==============================================================================
# HyperOS 4 China ROM — Restore All Debloated Packages (Tier 1 + Tier 2)
# Works via: ADB (from PC), Root shell, or Shizuku (rish) on Android.
# ==============================================================================

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LIST_DIR="$SCRIPT_DIR/../module/lists"
TIER1_LIST="$LIST_DIR/debloat_tier1.txt"
TIER2_LIST="$LIST_DIR/debloat_tier2.txt"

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

echo "=== Restoring Tier 1 Packages (pm install-existing) ==="
if [ -f "$TIER1_LIST" ]; then
  while IFS= read -r pkg; do
    pkg=$(printf '%s' "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    OUT=$(run_android "pm install-existing --user 0 $pkg" 2>&1 | tr -d '\r')
    echo "[RESTORE] $pkg -> $OUT"
  done < "$TIER1_LIST"
fi

echo ""
echo "=== Re-enabling Tier 2 Packages (pm enable) ==="
if [ -f "$TIER2_LIST" ]; then
  while IFS= read -r pkg; do
    pkg=$(printf '%s' "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    OUT=$(run_android "pm enable --user 0 $pkg" 2>&1 | tr -d '\r')
    echo "[ENABLE]  $pkg -> $OUT"
  done < "$TIER2_LIST"
fi

echo ""
echo "Restore complete."
