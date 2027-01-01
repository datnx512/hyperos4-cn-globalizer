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
ENABLE_HYPERISLAND_UPGRADE=1
ENABLE_HYPERISLAND_RRO=1
ENABLE_HYPERISLAND_LIVE_UPDATES=1
HYPERISLAND_GLOW_SHADER=0
HYPERISLAND_REDUCE_DEBUG_OVERHEAD=0
HYPERISLAND_MEDIA_TIMEOUT_MS=0
ISLAND_BRIDGE_MODE=auto
ISLAND_BRIDGE_APPS=""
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
# 3.5. Xiaomi HyperIsland Upgrade, Android 17 Live Updates & Bridge
# ==============================================================================
if [ "$ENABLE_HYPERISLAND_UPGRADE" = "1" ]; then
  # Ensure native Dynamic Island & Blur flags remain enabled (preserve rear screen sync)
  settings put global support_dynamic_island 1
  settings put global support_dynamic_island_blur 1
  settings put secure sub_screen_notification_enable 1
  settings put secure sub_screen_notification_detail_enable 1

  # Live-sync HyperIsland runtime props (opt-in advanced tuning only)
  for rp in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /data/adb/ap/bin/resetprop; do
    if [ -x "$rp" ]; then
      "$rp" ro.hyperos.island_bridge_mode "${ISLAND_BRIDGE_MODE:-auto}"
      "$rp" ro.hyperos.island_bridge_apps "${ISLAND_BRIDGE_APPS}"
      if [ "$HYPERISLAND_GLOW_SHADER" = "1" ]; then
        "$rp" debug.shader.island_glow.supported true
        "$rp" debug.shader.island_glow.resource true
      fi
      if [ "$HYPERISLAND_REDUCE_DEBUG_OVERHEAD" = "1" ]; then
        "$rp" feature.island.debug false
        "$rp" feature.island.reparent_element.debug false
      fi
      if [ -n "$HYPERISLAND_MEDIA_TIMEOUT_MS" ] && [ "$HYPERISLAND_MEDIA_TIMEOUT_MS" != "0" ]; then
        "$rp" debug.sysui.miui.media.notif.timeout "$HYPERISLAND_MEDIA_TIMEOUT_MS"
      fi
      break
    fi
  done

  # Install/update built-in HyperIsland Bridge safely post-boot via pm install (zero /system_ext/app overlay)
  BRIDGE_APK="$MODDIR/files/HyperOSIslandBridge.apk"
  BRIDGE_STAMP="$MODDIR/.bridge_apk.sha256"
  if [ -f "$BRIDGE_APK" ]; then
    case "$ISLAND_BRIDGE_MODE" in
      off|hyperbridge) ;;
      *)
        CUR_HASH=$(sha256sum "$BRIDGE_APK" 2>/dev/null | awk '{print $1}')
        PREV_HASH=$(cat "$BRIDGE_STAMP" 2>/dev/null | tr -d '\r\n')
        if ! is_pkg_installed com.hyperos4.cn.globalizer.islandbridge || \
           { [ -n "$CUR_HASH" ] && [ "$CUR_HASH" != "$PREV_HASH" ]; }; then
          TMP_BRIDGE="/data/local/tmp/hyperos_island_bridge.apk"
          cp -f "$BRIDGE_APK" "$TMP_BRIDGE" 2>/dev/null
          chmod 0644 "$TMP_BRIDGE" 2>/dev/null
          if pm install -r -g --user 0 "$TMP_BRIDGE" >/dev/null 2>&1; then
            [ -n "$CUR_HASH" ] && printf '%s\n' "$CUR_HASH" > "$BRIDGE_STAMP"
          fi
          rm -f "$TMP_BRIDGE" 2>/dev/null
        fi
        ;;
    esac
  fi

  # Auto-grant Android 16/17 Promoted Ongoing / Live Updates AppOp to Global & VN apps
  if [ "$ENABLE_HYPERISLAND_LIVE_UPDATES" = "1" ]; then
    LIVE_PKGS="
      com.hyperos4.cn.globalizer.islandbridge
      com.d4viddf.hyperbridge
      com.google.android.apps.maps
      vn.vietmap.live
      com.waze
      com.google.android.googlequicksearchbox
      com.google.android.apps.bard
      com.google.android.deskclock
      com.google.android.dialer
      com.grabtaxi.passenger
      com.gsm.customer
      xyz.be.customer
      com.shopee.vn
      com.foody.vn.activity
      com.ubercab
      com.ubercab.eats
      com.zing.zalo
      org.telegram.messenger
      com.facebook.orca
      com.whatsapp
      com.discord
      com.spotify.music
      com.google.android.apps.youtube.music
      com.mochy.mochymusic
      com.android.chrome
      com.android.providers.downloads
      com.android.providers.downloads.ui
    "
    if [ -n "$ISLAND_BRIDGE_APPS" ]; then
      EXTRA_PKGS=$(echo "$ISLAND_BRIDGE_APPS" | tr ',' ' ')
      LIVE_PKGS="$LIVE_PKGS $EXTRA_PKGS"
    fi
    for pkg in $LIVE_PKGS; do
      if is_pkg_installed "$pkg"; then
        cmd appops set --user 0 "$pkg" POST_PROMOTED_NOTIFICATIONS allow >/dev/null 2>&1
      fi
    done
  fi

  # Empower HyperIsland Bridge(s): permissions, Doze & HyperOS Millet exemptions
  CUR_MILLET=$(settings get system MILLET_NO_RESTRICT_APP 2>/dev/null)
  MILLET_CHANGED=0
  for bpkg in com.hyperos4.cn.globalizer.islandbridge com.d4viddf.hyperbridge; do
    if is_pkg_installed "$bpkg"; then
      pm grant --user 0 "$bpkg" android.permission.POST_NOTIFICATIONS >/dev/null 2>&1
      cmd appops set --user 0 "$bpkg" POST_PROMOTED_NOTIFICATIONS allow >/dev/null 2>&1
      for op in RUN_IN_BACKGROUND RUN_ANY_IN_BACKGROUND WAKE_LOCK; do
        cmd appops set --user 0 "$bpkg" "$op" allow >/dev/null 2>&1
      done
      dumpsys deviceidle whitelist +"$bpkg" >/dev/null 2>&1
      case ",$CUR_MILLET," in
        *",$bpkg,"*) ;;
        *)
          if [ -z "$CUR_MILLET" ] || [ "$CUR_MILLET" = "null" ]; then
            CUR_MILLET="$bpkg"
          else
            CUR_MILLET="${CUR_MILLET},${bpkg}"
          fi
          MILLET_CHANGED=1
          ;;
      esac
    fi
  done
  [ "$MILLET_CHANGED" -eq 1 ] && settings put system MILLET_NO_RESTRICT_APP "$CUR_MILLET"

  # Manage built-in HyperIsland Bridge NotificationListenerService safely (preserve user listeners)
  BRIDGE_COMP="com.hyperos4.cn.globalizer.islandbridge/com.hyperos4.cn.globalizer.islandbridge.IslandBridgeService"
  if is_pkg_installed com.hyperos4.cn.globalizer.islandbridge; then
    case "$ISLAND_BRIDGE_MODE" in
      off|hyperbridge)
        cmd notification disallow_listener "$BRIDGE_COMP" >/dev/null 2>&1
        ;;
      *)
        cmd notification allow_listener "$BRIDGE_COMP" >/dev/null 2>&1
        CUR_LISTENERS=$(settings get secure enabled_notification_listeners 2>/dev/null | tr -d '\r\n')
        case ":$CUR_LISTENERS:" in
          *":$BRIDGE_COMP:"*) ;;
          *)
            if [ -z "$CUR_LISTENERS" ] || [ "$CUR_LISTENERS" = "null" ]; then
              settings put secure enabled_notification_listeners "$BRIDGE_COMP" >/dev/null 2>&1
            else
              settings put secure enabled_notification_listeners "${CUR_LISTENERS}:${BRIDGE_COMP}" >/dev/null 2>&1
            fi
            ;;
        esac
        ;;
    esac
  fi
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
