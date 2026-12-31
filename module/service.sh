#!/system/bin/sh
# ==============================================================================
# HyperOS 4 CN Globalizer - service.sh
# Runs after boot + FBE unlock (Direct Boot safe). Pass "--now" to skip wait.
# ==============================================================================
export PATH="/system/bin:/system/xbin:/vendor/bin"
MODDIR="${0%/*}"

# Default config values
ENABLE_GEMINI_LIVE=1
ENABLE_CIRCLE_TO_SEARCH=1
ENABLE_GOOGLE_HOME_DISCOVER=1
ENABLE_ASK_GEMINI=1
ASK_GEMINI_MODE=overlay
SWIPE_UP_SEARCH_APP="rk.android.app.pixelsearch"
ENABLE_MOD_DEVICE_GLOBAL=0
ENABLE_DEBLOAT_TIER1=0
ENABLE_DEBLOAT_TIER2=0
ENABLE_DISABLE_OTA=0

[ -f "$MODDIR/config.prop" ] && . "$MODDIR/config.prop"

if [ "$1" != "--now" ]; then
  # 1. Wait for Android boot completion
  while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 2
  done

  # 2. Wait until User 0 is ACTUALLY UNLOCKED (FBE decrypted; Google App is directBootAware=false)
  while ! dumpsys user 2>/dev/null | grep -A 5 "UserInfo{0:" | grep -q "RUNNING_UNLOCKED"; do
    sleep 3
  done
  sleep 5
fi

# Helper: check if package is installed for user 0
is_pkg_installed() {
  pm path --user 0 "$1" >/dev/null 2>&1
}

# Helper: check if package is in protected_packages.txt
is_protected() {
  [ -f "$MODDIR/lists/protected_packages.txt" ] && \
    grep -Fxq "$1" "$MODDIR/lists/protected_packages.txt" 2>/dev/null
}

# Helper: check if an enabled non-Chinese typing IME is installed (e.g. Gboard, SwiftKey)
has_alternative_ime() {
  for ime_line in $(ime list -s 2>/dev/null); do
    ime_pkg="${ime_line%%/*}"
    case "$ime_pkg" in
      ""|com.baidu.input_mi|com.iflytek.inputmethod.miui|com.sohu.inputmethod.sogou.xiaomi|com.miui.securityinputmethod|com.google.android.tts)
        ;;
      *)
        return 0
        ;;
    esac
  done
  return 1
}

# ==============================================================================
# 1. Full Gemini Live & Google Assistant
# ==============================================================================
if [ "$ENABLE_GEMINI_LIVE" = "1" ] && is_pkg_installed com.google.android.googlequicksearchbox; then
  # Grant essential runtime permissions & appops for Gemini Live (Mic, Camera, Overlay, Bluetooth, Background)
  for pkg in com.google.android.googlequicksearchbox com.google.android.apps.bard; do
    if is_pkg_installed "$pkg"; then
      for perm in \
        android.permission.RECORD_AUDIO \
        android.permission.CAMERA \
        android.permission.POST_NOTIFICATIONS \
        android.permission.BLUETOOTH_CONNECT; do
        pm grant --user 0 "$pkg" "$perm" >/dev/null 2>&1
      done
      for op in SYSTEM_ALERT_WINDOW RUN_IN_BACKGROUND RUN_ANY_IN_BACKGROUND WAKE_LOCK; do
        cmd appops set --user 0 "$pkg" "$op" allow >/dev/null 2>&1
      done
    fi
  done

  # Bind Assistant role, VoiceInteractionService, Screen Context & Power/Corner triggers
  for i in 1 2 3 4 5; do
    cmd role set-bypassing-role-qualification true >/dev/null 2>&1
    cmd role add-role-holder --user 0 android.app.role.ASSISTANT com.google.android.googlequicksearchbox >/dev/null 2>&1
    cmd role set-bypassing-role-qualification false >/dev/null 2>&1

    settings put secure assistant "com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService"
    settings put secure voice_interaction_service "com.google.android.googlequicksearchbox/com.google.android.voiceinteraction.GsaVoiceInteractionService"
    settings put secure voice_recognition_service "com.google.android.googlequicksearchbox/com.google.android.voicesearch.serviceapi.GoogleRecognitionService"
    settings put secure assist_structure_enabled 1
    settings put secure assist_screenshot_enabled 1
    settings put secure assist_disclosure_enabled 1
    settings put secure assist_touch_gesture_enabled 1
    settings put secure assist_long_press_home_enabled 1
    settings put secure assist_gesture_enabled 1
    settings put global power_button_long_press 5
    settings put secure power_button_long_press 5
    settings put system long_press_power_key launch_google_search

    sleep 2
    if dumpsys voiceinteraction 2>/dev/null | grep -q "mBound=true"; then
      break
    fi
    sleep 3
  done

  # Keep Google & Gemini out of Doze and HyperOS Millet Freezer
  dumpsys deviceidle whitelist +com.google.android.googlequicksearchbox >/dev/null 2>&1
  is_pkg_installed com.google.android.apps.bard && \
    dumpsys deviceidle whitelist +com.google.android.apps.bard >/dev/null 2>&1

  CUR_MILLET=$(settings get system MILLET_NO_RESTRICT_APP 2>/dev/null)
  for p in com.google.android.googlequicksearchbox com.google.android.apps.bard; do
    case ",$CUR_MILLET," in
      *",$p,"*) ;;
      *)
        if [ -z "$CUR_MILLET" ] || [ "$CUR_MILLET" = "null" ]; then
          CUR_MILLET="$p"
        else
          CUR_MILLET="${CUR_MILLET},${p}"
        fi
        ;;
    esac
  done
  settings put system MILLET_NO_RESTRICT_APP "$CUR_MILLET"
fi

# ==============================================================================
# 2. Native HyperOS 4 Circle to Search (Nav Bar Long-Press)
# ==============================================================================
if [ "$ENABLE_CIRCLE_TO_SEARCH" = "1" ] && is_pkg_installed com.google.android.googlequicksearchbox; then
  settings put system long_press_home_key launch_google_search
  settings put secure NavLongPress launch_google_search
  settings put secure search_all_entrypoints_enabled 1
  settings put secure search_press_hold_nav_handle_enabled 1
  settings put secure search_long_press_home_enabled 1

  # Re-enable Google App's ContextualSearch entrypoint (Google auto-disables it if
  # contextual_search service was missing on a prior boot before the RRO was mounted)
  pm enable --user 0 com.google.android.googlequicksearchbox/com.google.android.apps.search.omnient.host.contextualsearch.ContextualSearchServiceEntrypoint >/dev/null 2>&1

  # Start lightweight CLOCK_MONOTONIC ContextualSearch keeper
  setsid /system/bin/sh "$MODDIR/cts_keeper.sh" >/dev/null 2>&1 </dev/null &
fi

# ==============================================================================
# 3. Google Discover (-1 Screen), Home Search Bar & Ask Gemini Pill
# ==============================================================================
if [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ]; then
  settings put system open_personal_assistant 1
  settings put system switch_personal_assistant personal_assistant_google
  settings put system switch_personal_assistant_google 1
  settings put secure switch_personal_assistant personal_assistant_google
  if [ "$ENABLE_ASK_GEMINI" = "1" ] || [ "$ENABLE_MOD_DEVICE_GLOBAL" = "1" ]; then
    settings put system key_home_screen_search_bar 3
  else
    settings put system key_home_screen_search_bar 2
  fi
fi

if [ "$ENABLE_GOOGLE_HOME_DISCOVER" = "1" ] || [ "$ENABLE_ASK_GEMINI" = "1" ] || [ -n "$SWIPE_UP_SEARCH_APP" ]; then
  for rp in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /data/adb/ap/bin/resetprop; do
    if [ -x "$rp" ]; then
      "$rp" ro.hyperos.home_discover "${ENABLE_GOOGLE_HOME_DISCOVER:-1}"
      "$rp" ro.hyperos.ask_gemini_enable "${ENABLE_ASK_GEMINI:-1}"
      "$rp" ro.hyperos.ask_gemini_mode "${ASK_GEMINI_MODE:-overlay}"
      "$rp" ro.hyperos.swipe_up_search "${SWIPE_UP_SEARCH_APP}"
      break
    fi
  done
fi

# ==============================================================================
# 4. [OPTIONAL] One-Time Safe CN Debloat (Tier 1 & Tier 2)
# ==============================================================================
BACKUP_DIR="/storage/emulated/0/Download/hyperos4_cn_globalizer_backup"
RESTORE_SH="$BACKUP_DIR/restore_debloat.sh"

ensure_backup_header() {
  mkdir -p "$BACKUP_DIR" 2>/dev/null
  if [ ! -f "$RESTORE_SH" ]; then
    printf '%s\n' \
      '#!/system/bin/sh' \
      '# Auto-generated restore script by HyperOS 4 CN Globalizer' \
      '# Run via root/ADB/rish shell: sh restore_debloat.sh' \
      'export PATH="/system/bin:/system/xbin"' \
      '' > "$RESTORE_SH"
  fi
}

if [ "$ENABLE_DEBLOAT_TIER1" = "1" ] && [ ! -f "$MODDIR/.debloat_tier1_done" ] && [ -f "$MODDIR/lists/debloat_tier1.txt" ]; then
  ensure_backup_header
  ALT_IME=0
  has_alternative_ime && ALT_IME=1

  while IFS= read -r pkg; do
    pkg=$(echo "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    is_protected "$pkg" && continue

    # Never remove Chinese keyboards if user has no alternative IME installed!
    case "$pkg" in
      com.baidu.input_mi|com.iflytek.inputmethod.miui|com.sohu.inputmethod.sogou.xiaomi)
        [ "$ALT_IME" -eq 0 ] && continue
        ;;
    esac

    if is_pkg_installed "$pkg"; then
      if pm uninstall -k --user 0 "$pkg" >/dev/null 2>&1; then
        printf 'pm install-existing --user 0 %s\n' "$pkg" >> "$RESTORE_SH"
      fi
    fi
  done < "$MODDIR/lists/debloat_tier1.txt"
  touch "$MODDIR/.debloat_tier1_done"
fi

if [ "$ENABLE_DEBLOAT_TIER2" = "1" ] && [ ! -f "$MODDIR/.debloat_tier2_done" ] && [ -f "$MODDIR/lists/debloat_tier2.txt" ]; then
  ensure_backup_header
  while IFS= read -r pkg; do
    pkg=$(echo "$pkg" | tr -d '\r' | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$pkg" ] && continue
    is_protected "$pkg" && continue

    # MiuiHome checks com.miui.voiceassist to show the pill button (which our hook turns into Ask Gemini)
    if [ "$ENABLE_ASK_GEMINI" = "1" ] && [ "$pkg" = "com.miui.voiceassist" ]; then
      continue
    fi

    if is_pkg_installed "$pkg"; then
      if pm disable-user --user 0 "$pkg" >/dev/null 2>&1; then
        printf 'pm enable --user 0 %s\n' "$pkg" >> "$RESTORE_SH"
      fi
    fi
  done < "$MODDIR/lists/debloat_tier2.txt"
  touch "$MODDIR/.debloat_tier2_done"
fi

# ==============================================================================
# 5. [OPTIONAL] Disable HyperOS System OTA Updates
# ==============================================================================
if [ "$ENABLE_DISABLE_OTA" = "1" ]; then
  if is_pkg_installed com.android.updater; then
    pm uninstall -k --user 0 com.android.updater >/dev/null 2>&1
  fi
  settings put global ota_disable_automatic_update 1
  settings put system miui_updater_enable 0
  settings put secure miui_updater_enable 0
  settings put system auto_update 0
  settings put system miui_update_ready 0
fi
