# Universal Notification → HyperIsland Bridge (`HyperOSIslandBridge.apk`)

Minimal, 100% open-source, zero-Gradle Android `NotificationListenerService` compiled at build time by [`build_bridge.py`](build_bridge.py) (invoked automatically by [`build.sh`](../build.sh)). No compiled `.apk` binaries are committed to Git.

## Purpose
On Xiaomi HyperOS 4 China ROM (Android 17 / SDK 37), many global & Vietnam applications (Google Maps, Vietmap Live, Waze, Gemini Live, Grab, Xanh SM/GSM, Shopee, Zalo, Telegram, Messenger, WhatsApp, Discord, Chrome/DownloadManager, Google Clock) do not send Xiaomi's proprietary `miui.focus.param` payload.

`HyperOSIslandBridge` runs purely event-driven (`0%` idle CPU, zero polling loops) and converts eligible ongoing notifications into native HyperOS 4 HyperIsland capsules using **both**:
1. Native HyperOS 4 Focus JSON (`miui.focus.param` → `param_v2` + `param_island` + `miui.focus.pics`)
2. Android 16/17 Promoted Ongoing / Live Updates (`setRequestPromotedOngoing` + `setShortCriticalText`)

## Architecture & Coexistence
- Installed cleanly post-boot (after FBE unlock) via `pm install -r -g --user 0` in [`module/service.sh`](../module/service.sh) and cleanly removed on uninstall in [`module/uninstall.sh`](../module/uninstall.sh) (zero `/system_ext/app` or `/product/priv-app` overlayfs mount, zero bootloop risk, zero Zygisk/LSPosed).
- Automatically whitelisted in `miui.systemui.plugin` via `HyperOSIslandPluginOverlay.apk` (`config_canShowFocusPackages` + `config_canShowCustomFocusPackages`).
- **Smart Coexistence with HyperBridge (`com.d4viddf.hyperbridge`):** Controlled by `ISLAND_BRIDGE_MODE` in `config.prop`:
  - `auto` (default): active automatically, and seamlessly yields if `com.d4viddf.hyperbridge` is installed and enabled as a notification listener (prevents duplicate capsules).
  - `builtin`: always use the built-in bridge.
  - `hyperbridge`: do not mount built-in bridge; only whitelist & empower `com.d4viddf.hyperbridge`.
  - `off`: disable bridging (keep RRO whitelists and native Android 17 Live Updates).
- Extra packages can be bridged via comma-separated `ISLAND_BRIDGE_APPS` in `config.prop`.

## Build
```bash
python3 bridge/build_bridge.py dist/build/HyperOSIslandBridge.apk
```
Requires `javac`, `d8`, `aapt2`, and `python3`. Automatically compiles against Android SDK `android.jar` when present (e.g. GitHub Actions CI), or falls back to self-contained compile-time AOSP API stubs when building natively on Android.
