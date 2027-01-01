# Systemless RRO Overlays (`overlay/`)

Open-source Android Runtime Resource Overlays (RROs) compiled and v2-signed at build time by [`build_rro.py`](build_rro.py) (invoked automatically by [`build.sh`](../build.sh)). No compiled `.apk` binaries are committed to Git.

## Overlays Included

### 1. Contextual Search Overlay (`HyperOSContextualSearchOverlay.apk`)
- **Source:** `overlay/AndroidManifest.xml`, `overlay/res/values/config.xml`
- **Target:** `android` (`isStatic="true"`, `priority="999"`)
- **Mount:** `/vendor/overlay` (`u:object_r:vendor_overlay_file:s0`)
- **Purpose:** Sets `config_defaultContextualSearchPackageName = "com.google.android.googlequicksearchbox"` so Android 17 `SystemServer` starts `ContextualSearchManagerService` natively at boot, fixing the `MiuiHome` Rust panic when long-pressing the navigation bar for Circle to Search.

### 2. HyperIsland Plugin Overlay (`HyperOSIslandPluginOverlay.apk`)
- **Source:** `overlay/island_plugin/`
- **Target:** `miui.systemui.plugin` (`isStatic="true"`, `priority="999"`)
- **Mount:** `/vendor/overlay` (`u:object_r:vendor_overlay_file:s0`, plain EROFS — avoids Xiaomi `mi_ext` nested-overlayfs on `/product/overlay`)
- **Purpose:** Preserves 100% of Xiaomi's stock packages and unlocks Global & Vietnam apps across:
  - `config_canShowFocusPackages` & `config_canShowCustomFocusPackages`
  - `config_dynamic_island_miniwindow_media_whitelist` (YouTube Music, YouTube, Mochi Music, SoundCloud, Tidal, Deezer, VLC, Poweramp...)
  - `config_dynamic_island_live_update_blacklist` (locked empty so Live Updates are never blocked)
  - `immerse_island_high_priority_apps` & `island_state_callback_packages`

### 3. HyperIsland SystemUI Overlay (`HyperOSIslandSystemUIOverlay.apk`)
- **Source:** `overlay/island_systemui/`
- **Target:** `com.android.systemui` (`isStatic="true"`, `priority="999"`)
- **Mount:** `/vendor/overlay` (`u:object_r:vendor_overlay_file:s0`, plain EROFS — zero conflicts with `/product/overlay`)
- **Purpose:** Preserves 100% of Xiaomi's stock packages and expands:
  - `config_support_block_media_focus_list` (Global & VN media/video players)
  - `config_extra_timeout_media_whitelist` (keeps paused Media Island alive longer for Spotify, YouTube Music, Apple Music, Mochi Music, etc.)
  - `config_support_block_focus_global_list` & `important_section_whitelist`
  - `config_showPromotedNotificationsOnAOD = true`

## Build
```bash
python3 overlay/build_rro.py dist/build/HyperOSContextualSearchOverlay.apk
python3 overlay/build_rro.py --src-dir overlay/island_plugin dist/build/HyperOSIslandPluginOverlay.apk
python3 overlay/build_rro.py --src-dir overlay/island_systemui dist/build/HyperOSIslandSystemUIOverlay.apk
```
