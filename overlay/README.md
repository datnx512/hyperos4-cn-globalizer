# Contextual Search RRO Overlay (`HyperOSContextualSearchOverlay.apk`)

Open-source Android Runtime Resource Overlay (RRO) compiled and v2-signed at build time by [`build_rro.py`](build_rro.py) (invoked automatically by [`build.sh`](../build.sh)). No compiled `.apk` binaries are committed to Git.

## Purpose
On Xiaomi HyperOS 4 China ROM (Android 17 / SDK 37), `/system/framework/framework-res.apk` leaves `android:string/config_defaultContextualSearchPackageName` (`0x010402d5`) empty, causing `SystemServer.startOtherServices()` to skip starting `ContextualSearchManagerService`. Without the `contextual_search` Binder service, long-pressing the bottom navigation bar crashes `com.miui.home` inside `circle_to_search_helper::invoke` (`missing service: contextual_search: NAME_NOT_FOUND`).

This static RRO (`android:targetPackage="android"`, `android:isStatic="true"`, `android:priority="999"`) sets:
- `config_defaultContextualSearchPackageName = "com.google.android.googlequicksearchbox"`

Mounted systemlessly into `/vendor/overlay` via a tiny read-only `overlayfs` (512 KB `tmpfs` lowerdir, `u:object_r:vendor_overlay_file:s0`) in [`module/post-fs-data.sh`](../module/post-fs-data.sh), enabling native `ContextualSearchManagerService` at boot with zero metamodule and zero proprietary files.

## Build
```bash
python3 overlay/build_rro.py dist/build/HyperOSContextualSearchOverlay.apk
```
