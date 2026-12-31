#!/usr/bin/env sh
# ==============================================================================
# HyperOS 4 China ROM — Standalone Safe Debloat Script
# Works via: ADB (from PC), Root shell, or Shizuku (rish) on Android.
#
# Usage:
#   sh scripts/debloat.sh [--tier1] [--tier2] [--all] [--dry-run]
#   Default (no flags): --all (Tier 1 uninstall + Tier 2 disable)
# ==============================================================================

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LIST_DIR="$SCRIPT_DIR/../module/lists"
TIER1_LIST="$LIST_DIR/debloat_tier1.txt"
TIER2_LIST="$LIST_DIR/debloat_tier2.txt"
PROTECTED_LIST="$LIST_DIR/protected_packages.txt"

DO_TIER1=0
DO_TIER2=0
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --tier1)   DO_TIER1=1 ;;
    --tier2)   DO_TIER2=1 ;;
    --all)     DO_TIER1=1; DO_TIER2=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      echo "Usage: sh $0 [--tier1] [--tier2] [--all] [--dry-run]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [ "$DO_TIER1" -eq 0 ] && [ "$DO_TIER2" -eq 0 ]; then
  DO_TIER1=1
  DO_TIER2=1
fi

# Detect execution bridge (direct Android root/shell, rish/Shizuku, or PC adb)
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

is_protected() {
  [ -f "$PROTECTED_LIST" ] && grep -Fxq "$1" "$PROTECTED_LIST" 2>/dev/null
}

# Check for an enabled alternative typing IME before touching preinstalled Chinese keyboards
ALT_IME=0
IME_RAW=$(run_android "ime list -s" 2>/dev/null)
IME_OUT=$(printf '%s\n' "$IME_RAW" | tr -d '\r')
for ime_line in $IME_OUT; do
  ime_pkg="${ime_line%%/*}"
  case "$ime_pkg" in
    ""|com.baidu.input_mi|com.iflytek.inputmethod.miui|com.sohu.inputmethod.sogou.xiaomi|com.miui.securityinputmethod|com.google.android.tts)
      ;;
    *)
      ALT_IME=1
      break
      ;;
  esac
done

echo "=== HyperOS 4 CN Safe Debloat ==="
if [ "$ALT_IME" -eq 1 ]; then
  echo "[OK] Alternative keyboard detected — Chinese IMEs will be removed in Tier 1."
else
  echo "[SAFEGUARD] No alternative keyboard (e.g. Gboard) detected — Chinese IMEs will be SKIPPED."
fi

INST_RAW=$(run_android "pm list packages --user 0" 2>/dev/null)
INSTALLED=$(printf '%s\n' "$INST_RAW" | tr -d '\r' | sed 's/^package://')
EN_RAW=$(run_android "pm list packages -e --user 0" 2>/dev/null)
ENABLED=$(printf '%s\n' "$EN_RAW" | tr -d '\r' | sed 's/^package://')

if [ "$DO_TIER1" -eq 1 ] && [ -f "$TIER1_LIST" ]; then
  echo ""
  echo "--- Tier 1: Uninstall for user 0 (reversible via pm install-existing) ---"
  while IFS= read -r pkg; do
    pkg=$(printf '%s' "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    is_protected "$pkg" && { echo "[SKIP-PROTECTED] $pkg"; continue; }

    if printf '%s\n' "$INSTALLED" | grep -Fxq "$pkg"; then
      case "$pkg" in
        com.baidu.input_mi|com.iflytek.inputmethod.miui|com.sohu.inputmethod.sogou.xiaomi)
          if [ "$ALT_IME" -eq 0 ]; then
            echo "[SKIP-NO-ALT-IME] $pkg"
            continue
          fi
          ;;
      esac

      if [ "$DRY_RUN" -eq 1 ]; then
        echo "[DRY-RUN uninstall] $pkg"
      else
        OUT=$(run_android "pm uninstall -k --user 0 $pkg" 2>&1 | tr -d '\r')
        echo "[UNINSTALL] $pkg -> $OUT"
      fi
    fi
  done < "$TIER1_LIST"
fi

if [ "$DO_TIER2" -eq 1 ] && [ -f "$TIER2_LIST" ]; then
  echo ""
  echo "--- Tier 2: Disable for user 0 (reversible via pm enable) ---"
  while IFS= read -r pkg; do
    pkg=$(printf '%s' "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    is_protected "$pkg" && { echo "[SKIP-PROTECTED] $pkg"; continue; }

    if printf '%s\n' "$ENABLED" | grep -Fxq "$pkg"; then
      if [ "$DRY_RUN" -eq 1 ]; then
        echo "[DRY-RUN disable] $pkg"
      else
        OUT=$(run_android "pm disable-user --user 0 $pkg" 2>&1 | tr -d '\r')
        echo "[DISABLE] $pkg -> $OUT"
      fi
    fi
  done < "$TIER2_LIST"
fi

echo ""
echo "Done! To restore everything at any time, run: sh scripts/restore_debloat.sh"
