# Changelog

## v1.2.1
- **Fix Native Circle to Search (Nav Bar Long-Press Crash on Android 17 CN ROM):**
  - Added an open-source, pure-AOSP static RRO overlay (`overlay/` → `HyperOSContextualSearchOverlay.apk`, compiled with `aapt2` and v2-signed in pure Python by `overlay/build_rro.py`, zero proprietary binaries) mounted systemlessly onto `/vendor/overlay` via `tmpfs`-backed read-only `overlayfs` in `post-fs-data.sh`.
  - Overrides `android:string/config_defaultContextualSearchPackageName` (`0x010402d5`) to `com.google.android.googlequicksearchbox` so `SystemServer.startOtherServices()` starts `ContextualSearchManagerService` natively at boot — eliminating the `missing service: contextual_search: NAME_NOT_FOUND` Rust panic in `com.miui.home` (`circle_to_search_helper::invoke`) when long-pressing the navigation bar.
  - Automatically re-enables Google App's `ContextualSearchServiceEntrypoint` component in `service.sh` and adds live `ContextualSearchManagerService` & RRO diagnostics to `action.sh`.
- **Fix Google Discover (-1 Leftmost Screen) Without Breaking Rear Screen / Camera:**
  - Extended `native/ask_gemini_hook.c` with a `__system_property_get` GOT hook in `libhyper_os_sys.dylib.so`, `libapp_launcher.so`, and `libhyper_os_flutter.so` that spoofs `ro.product.mod_device` → `<device>_global` **strictly inside `com.miui.home` only** (controlled by `ro.hyperos.home_discover`).
  - Fixes Flutter/Dart's `Not international build, skip registration` check so `GoogleOverlaySwipeController` registers and swiping right on the leftmost home screen smoothly opens Google Discover (`GoogleDiscoverWindow`), while keeping system-wide `ro.product.mod_device` untouched for the Xiaomi 17 Pro rear screen (`com.xiaomi.subscreencenter`) and Leica Camera.
  - Also sets `switch_personal_assistant_google=1` in `service.sh` and adds independent `ro.hyperos.ask_gemini_enable` / `ro.hyperos.home_discover` runtime toggles.

## v1.2.0
- **Unified Swipe-Up Search — Google Web + Local On-Device Search (`SWIPE_UP_SEARCH_APP`):**
  - Extended `native/ask_gemini_hook.c` with a `Scene_start_activity` GOT hook in `libapp_launcher.so` that intercepts Home screen swipe-up global search (`GLOBAL_SEARCH` / `GoogleAppGlobalSearchImplicitGateway`, while preserving direct Google App icon taps) and redirects it to any unified local+Google search app configured via `SWIPE_UP_SEARCH_APP` in `config.prop` (default: **Pixel Search** `rk.android.app.pixelsearch`).
  - Automatic fallback: if the configured app is not installed yet, seamlessly falls back to default Google Search without breaking the gesture.
  - Supports instant live switching via KernelSU Manager **Action** button (`action.sh`) with installation diagnostics — no reboot required after installing Pixel Search or changing `SWIPE_UP_SEARCH_APP`.

## v1.1.0
- **Home Screen "Ask Gemini" Pill (`ENABLE_ASK_GEMINI=1`, `ASK_GEMINI_MODE=overlay|app`):**
  - Replaces the HyperOS 4 home screen `"Ask XiaoAi"` pill button above the dock with **`[Gemini sparkle] Ask Gemini`** (English) and **`[Gemini sparkle] Hỏi Gemini`** (Vietnamese) without touching `MiuiHome.apk` (APK v3 signature stays 100% intact) and without requiring Zygisk/LSPosed or a KernelSU metamodule.
  - Added open-source ARM64 PAC+BTI native runtime hook (`native/ask_gemini_hook.c`) + pure-Python anti-aliased Gemini sparkle icon generator (`native/gen_gemini_icons.py`) compiled automatically by `build.sh` and GitHub Actions CI.
  - Extended `module/patch_hyperos_lib.sh` with `--inject-needed <libname>` (pure-BusyBox `DT_SONAME` → `DT_NEEDED` rewrite) and added `tmpfs`-backed read-only `overlayfs` staging in `module/post-fs-data.sh` (compatible with Android `f2fs` casefold `/data`, with automatic bind-mount fallback).
  - Redirects tapping the pill from `com.miui.voiceassist/VoiceService` directly to Google Gemini (`overlay` floating sheet via `ACTION_ASSIST`, or full `app` via `com.google.android.apps.bard`) using native HyperOS `Scene_start_activity` + `intent_parse_uri`.
  - Automatically preserves `com.miui.voiceassist` during Tier 2 debloat when `ENABLE_ASK_GEMINI=1` so `MiuiHome` keeps rendering the pill button, and adds live hook diagnostics to `action.sh`.

## v1.0.0
- Initial public release tested on **Xiaomi 17 Pro (`pandora`)**, HyperOS `OS4.0.6.0.XBLCNXM` (China ROM, Android 17 / SDK 37, KernelSU 3.4.2).
- **Full Gemini Live & Google Assistant unlock:** strips `cn.google.services` from both `/product` and `/odm`, sets `GOOGLE_BUILD` / `GOOGLE_EXPERIENCE`, Direct-Boot-safe `GsaVoiceInteractionService` binding, Doze + HyperOS Millet exemptions, power button & corner swipe triggers.
- **Native HyperOS 4 Circle to Search:** unlocks Rust `circle_to_search_helper` on bottom navigation bar long-press with a zero-standby-drain `CLOCK_MONOTONIC` Android 17 `ContextualSearch` keeper.
- **Google Discover (-1 screen) & Home Search Bar:** ships a pure-BusyBox ELF64 dynamic patcher (`patch_hyperos_lib.sh`, ARM64 PAC+BTI safe) that patches `MiuiOsBuild_is_global_build` & `MiuiOsBuild_is_international_build` on-device without redistributing any proprietary Xiaomi binaries.
- **Optional Safe Debloat & OTA Blocker:** configurable via `config.prop` (with alternative-IME & protected-package safeguards) plus standalone `scripts/` for ADB / Shizuku (`rish`).
- **KernelSU Manager Action button (`action.sh`):** live health diagnostics and instant config re-apply.
