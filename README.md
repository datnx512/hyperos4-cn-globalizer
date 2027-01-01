# HyperOS 4 CN Globalizer

[![Release](https://img.shields.io/github/v/release/datnx512/hyperos4-cn-globalizer?include_prereleases)](https://github.com/datnx512/hyperos4-cn-globalizer/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

All-in-one **KernelSU / Magisk** systemless module & standalone toolkit for **Xiaomi HyperOS 4 China ROM (Android 17+)** — unlocking **Full Gemini Live**, **Native Circle to Search**, **Google Discover (-1 Screen)**, **Home Search Bar**, plus optional **Safe CN Debloat** and **OTA Blocker**.

> **Tested & Verified on:** Xiaomi 17 Pro (`25098PN5AC`, codename `pandora`) · HyperOS `OS4.0.6.0.XBLCNXM` (CN ROM) · Android 17 (SDK 37) · KernelSU `3.4.2` (works with **zero metamodule** required).

---

## Tính năng chính / Key Features

1. **Full Gemini Live & Google Assistant (`ENABLE_GEMINI_LIVE=1`)**
   - Gỡ hoàn toàn cờ giới hạn nội địa `cn.google.services` ở **cả hai phân vùng** `/product/etc/permissions/cn.google.services.xml` và `/odm/etc/permissions/com.gnss.bds_preference.xml`.
   - Khai báo `GOOGLE_BUILD` & `GOOGLE_EXPERIENCE`, tự động gán `android.app.role.ASSISTANT` và `GsaVoiceInteractionService` **an toàn với Direct Boot** (chờ giải mã FBE `RUNNING_UNLOCKED` sau khởi động lại).
   - Tự cấp quyền Mic/Camera/Overlay/Bluetooth, thêm Google & Gemini vào ngoại lệ **Doze** và **HyperOS Millet Freezer** để Gemini Live chạy nền ngay cả khi tắt màn hình.
   - Gán **giữ nút nguồn (0.5s)** & **vuốt góc màn hình** mở trực tiếp Gemini Overlay.

2. **Native HyperOS 4 Circle to Search (`ENABLE_CIRCLE_TO_SEARCH=1`)**
   - Vì `MiuiHome.apk` trên HyperOS 4 đã được viết lại hoàn toàn bằng **Flutter + Rust** (không dùng Dalvik/ART nên Xposed/LSPosed không thể hook), module mở khóa trực tiếp nhân Rust gốc `circle_to_search_helper` bằng feature `android.software.contextualsearch` + `com.google.android.feature.CONTEXTUAL_SEARCH` và khóa `NavLongPress=launch_google_search`.
   - Tích hợp **RRO Overlay mã nguồn mở** (`overlay/` → `HyperOSContextualSearchOverlay.apk`, mount systemless lên `/vendor/overlay`) ghi đè `config_defaultContextualSearchPackageName=com.google.android.googlequicksearchbox` để Android 17 `SystemServer` khởi động `ContextualSearchManagerService` nguyên bản ngay khi boot (khắc phục lỗi crash `MiuiHome` khi nhấn giữ thanh điều hướng), kèm tiến trình siêu nhẹ `cts_keeper.sh` (dùng `CLOCK_MONOTONIC` → **0% hao pin chờ**).

3. **Home Screen "Ask Gemini" Pill & Unified Swipe-Up Search (`ENABLE_ASK_GEMINI=1`, `SWIPE_UP_SEARCH_APP`)**
   - Biến nút viên thuốc **Ask XiaoAi** phía trên thanh Dock của màn hình chính HyperOS 4 (`com.miui.home`) thành **Ask Gemini** (tiếng Anh) / **Hỏi Gemini** (tiếng Việt) kèm biểu tượng **ngôi sao Gemini 4 cánh** (tự thích ứng nền sáng/tối) và **chạm mở thẳng Google Gemini** (`overlay` nổi mặc định hoặc `app`).
   - **Kết hợp Tìm kiếm Google + Tìm kiếm nội bộ (`v1.2.0+`):** Cử chỉ **vuốt từ dưới lên** trên màn hình chính tự động mở **Pixel Search** (`rk.android.app.pixelsearch` — hoặc bất kỳ app tìm kiếm nào cấu hình trong `SWIPE_UP_SEARCH_APP`) để tìm **cùng lúc Google Web + Ứng dụng + Danh bạ + Tệp tin + Cài đặt** trên 1 thanh tìm kiếm duy nhất. Nếu máy chưa cài Pixel Search, tự động fallback mượt về Google Search mặc định!
   - Hoạt động bằng **native runtime hook mã nguồn mở** (`native/ask_gemini_hook.c`, chuẩn ARM64 PAC+BTI) được nạp qua `DT_NEEDED` + `overlayfs` chỉ đọc trên `/system_ext/lib64` — **không chỉnh sửa `MiuiHome.apk`** (giữ nguyên 100% chữ ký APK v3), **không cần Zygisk/LSPosed**, **không cần metamodule**.

4. **Google Discover (-1 Screen) & Home Search Bar (`ENABLE_GOOGLE_HOME_DISCOVER=1`)**
   - **Không chứa bất kỳ binary độc quyền nào của Xiaomi trong repo.**
   - Tích hợp **Pure-BusyBox ELF64 ARM64 Dynamic Patcher** (`module/patch_hyperos_lib.sh`): tự động đọc bảng `.dynsym`/`.dynstr` và `PT_LOAD` ngay trên máy khi cài để tìm offset của `MiuiOsBuild_is_global_build` và `MiuiOsBuild_is_international_build` trong `/system_ext/lib64/libhyper_os_system_public.so`, rồi vá bản sao systemless bằng lệnh ARM64 an toàn **PAC + BTI** (`paciasp; mov w0, #1; autiasp; ret`).
   - Giả lập `ro.product.mod_device=<device>_global` **chỉ riêng trong tiến trình `com.miui.home`** qua GOT hook `__system_property_get`, giúp giao diện Flutter của MiuiHome đăng ký đầy đủ `GoogleOverlaySwipeController` (vuốt sang trang tin tức Google bên trái ngoài cùng) và thanh Google Search Bar mà **giữ nguyên `ro.product.mod_device` toàn hệ thống** (an toàn tuyệt đối cho màn hình phụ `com.xiaomi.subscreencenter` và Leica Camera!).
   - Đặt `ro.com.miui.rsa=tier1`, `ro.com.miui.rsa.search=tier1`, `switch_personal_assistant=personal_assistant_google` — mở khóa `GoogleLauncherOverlayHandler` mà **không cần đổi vùng hệ thống**.

5. **Xiaomi HyperIsland (Super Island) Upgrade & Optimization (`ENABLE_HYPERISLAND_UPGRADE=1`, `v1.3.0+`)**
   - **Mở khóa Whitelist Global & VN qua Static RRO (`/vendor/overlay`, priority `2000`, 0 sửa APK hệ thống, 0 cần Zygisk/LSPosed):**
     - `HyperOSIslandPluginOverlay.apk` (`miui.systemui.plugin`): mở rộng `config_canShowFocusPackages`, `config_canShowCustomFocusPackages`, mở khóa **kéo mở Mini-Window từ Media Island** (`config_dynamic_island_miniwindow_media_whitelist`) cho **YouTube Music, YouTube, Mochi Music, SoundCloud, Tidal, Deezer, VLC, Poweramp...**, khóa rỗng `config_dynamic_island_live_update_blacklist`, và giữ nguyên 100% gói hệ thống Xiaomi.
     - `HyperOSIslandSystemUIOverlay.apk` (`com.android.systemui`): mở rộng `config_support_block_media_focus_list`, kéo dài thời gian giữ Media Island khi tạm dừng (`config_extra_timeout_media_whitelist`), và khóa `config_showPromotedNotificationsOnAOD=true`.
   - **Android 17 Native Live Updates (`ENABLE_HYPERISLAND_LIVE_UPDATES=1`):** Tự động cấp `POST_PROMOTED_NOTIFICATIONS` cho các ứng dụng Global/VN đã cài trên máy (Google Maps, Vietmap Live, Waze, Gemini Live, Grab, Xanh SM/GSM, Shopee, Zalo, Telegram, Messenger, Spotify, YouTube Music, Chrome/Downloads...), xử lý lỗi ROM CN chặn Live Updates.
   - **Tối ưu Shader, Độ mượt & Thời gian chờ:** Kích hoạt GPU `IslandGlowShader` gốc (`HYPERISLAND_GLOW_SHADER=1`), tắt log/trace debug thừa (`HYPERISLAND_REDUCE_DEBUG_OVERHEAD=1`) giúp animation 120Hz mượt hơn, và giữ Media Island lâu hơn (`HYPERISLAND_MEDIA_TIMEOUT_MS=600000`).
   - **Universal Notification → HyperIsland Bridge tích hợp (`bridge/` → `HyperOSIslandBridge.apk`, `ISLAND_BRIDGE_MODE=auto`):** Dịch vụ `NotificationListenerService` mã nguồn mở siêu nhẹ (~22 KB, thuần event-driven 0% CPU chờ, mount systemless trên `/system_ext/app`) tự chuyển thông báo dẫn đường (Google Maps, Vietmap Live, Waze), phiên **Gemini Live**, đặt xe/giao hàng (Grab, Xanh SM/GSM, Be, Shopee), cuộc gọi OTT (Zalo, Telegram, Messenger, WhatsApp, Discord), tải file & hẹn giờ thành viên thuốc HyperIsland gốc (`miui.focus.param` + Android 17 `setRequestPromotedOngoing`). Tự động nhường quyền nếu máy đang dùng **HyperBridge** (`com.d4viddf.hyperbridge`) để không bao giờ bị trùng đảo!

6. **Safe CN Debloat & OTA Blocker (Tùy chọn / Optional)**
   - **Tier 1 (40 gói — `pm uninstall -k --user 0`):** Quảng cáo (MSA), Analytics, Telemetry, Bloatware, Game Center, CN Wallet/TSM, bàn phím TQ *(tự động bỏ qua bàn phím TQ nếu máy chưa cài Gboard/bàn phím thay thế!)*.
   - **Tier 2 (16 gói — `pm disable-user --user 0`):** Hệ sinh thái XiaoAI, Mi Browser, App Vault, CleanMaster, GreenGuard *(tự động giữ `com.miui.voiceassist` khi bật `ENABLE_ASK_GEMINI=1` để MiuiHome luôn hiển thị nút pill)*.
   - **Luôn bảo vệ (`protected_packages.txt`):** Màn hình phụ (`com.xiaomi.subscreencenter`), Camera, Gallery, SecurityCenter, FindDevice, MiuiHome, ThemeManager, Mi Fitness, Mi Home, IR Remote, Google Core.
   - **OTA Blocker:** Tắt `com.android.updater` và 4 cờ tự động cập nhật hệ thống cho máy đã unlock & root.

---

## Cài đặt / Installation

### Cách 1: Cài KernelSU Module (Khuyên dùng / Recommended)

1. Cài trước ứng dụng **Google** (`com.google.android.googlequicksearchbox`), **Gemini** (`com.google.android.apps.bard`), **Speech Recognition & Synthesis from Google** (`com.google.android.tts`), và *(khuyên dùng cho tìm kiếm nội bộ + Google)* **Pixel Search** (`rk.android.app.pixelsearch`) từ Play Store.
2. Tải file `hyperos4-cn-globalizer-v*.zip` từ mục [**Releases**](https://github.com/datnx512/hyperos4-cn-globalizer/releases) (hoặc tự build bằng `bash build.sh`).
3. Mở **KernelSU Manager** → tab **Modules** → **Install** → chọn file `.zip`.
4. Khởi động lại máy (**Reboot**).
5. Mở app **Gemini** → Settings → chọn **Google Digital Assistant → Gemini** (và bật **Gemini on lock screen** nếu cần).
6. Mở **KernelSU Manager** → nhấn nút **Action** trên module bất kỳ lúc nào để xem bảng chẩn đoán trực tiếp và áp dụng lại `config.prop`.

### Cách 2: Chạy Script Debloat / Tắt OTA độc lập (Không cần flash module)

Hỗ trợ chạy qua **ADB** từ máy tính, **Root shell**, hoặc **Shizuku (`rish`)** trực tiếp trên điện thoại:

```bash
# Xem trước các gói sẽ xử lý (không tác động máy)
sh scripts/debloat.sh --dry-run

# Chạy Debloat an toàn (Tier 1 + Tier 2)
sh scripts/debloat.sh --all

# Khôi phục lại toàn bộ gói đã gỡ / tắt bất kỳ lúc nào
sh scripts/restore_debloat.sh

# Tắt / Bật lại cập nhật hệ thống OTA
sh scripts/disable_ota.sh
sh scripts/restore_ota.sh
```

> **Lưu ý trên Android (`/storage/emulated/0`):** Phân vùng bộ nhớ dùng chung gắn cờ `noexec`, vì vậy luôn chạy bằng `sh scripts/<tên_file>.sh` thay vì `./scripts/<tên_file>.sh`.

---

## Tùy chỉnh tính năng / Configuration (`config.prop`)

Chỉnh sửa file `/data/adb/modules/hyperos4_cn_globalizer/config.prop` (`1` = bật, `0` = tắt), sau đó nhấn nút **Action** trong KernelSU Manager hoặc khởi động lại máy. File `config.prop` được **tự động giữ nguyên** khi cập nhật module lên phiên bản mới.

| Biến / Key | Mặc định | Mô tả / Description |
| :--- | :---: | :--- |
| `ENABLE_GEMINI_LIVE` | `1` | Gỡ `cn.google.services`, bật Assistant/VoiceInteraction (Direct Boot safe), cấp quyền, Doze/Millet, gán nút nguồn & vuốt góc |
| `ENABLE_CIRCLE_TO_SEARCH` | `1` | Mở khóa Circle to Search gốc HyperOS 4 (nhấn giữ thanh điều hướng) + `cts_keeper.sh` |
| `ENABLE_GOOGLE_HOME_DISCOVER` | `1` | Vá động `libhyper_os_system_public.so` + `ro.com.miui.rsa=tier1` + `personal_assistant_google` |
| `ENABLE_ASK_GEMINI` | `1` | Biến nút **Ask XiaoAi** trên màn hình chính thành **Ask Gemini** (chữ EN/VI, icon ngôi sao Gemini, chạm mở Google Gemini) |
| `ASK_GEMINI_MODE` | `overlay` | Chế độ mở khi chạm nút Ask Gemini: `overlay` (khung Gemini nổi) hoặc `app` (mở app Google Gemini toàn màn hình) |
| `SWIPE_UP_SEARCH_APP` | `rk.android.app.pixelsearch` | App tìm kiếm hợp nhất (Google + nội bộ) khi vuốt từ dưới lên; tự fallback về Google Search nếu chưa cài; để `""` để giữ mặc định |
| `ENABLE_HYPERISLAND_UPGRADE` | `1` | Nâng cấp Xiaomi HyperIsland: RRO mở khóa Whitelist Global/VN & Media Mini-Window trên `/vendor/overlay`, Android 17 Live Updates & Bridge |
| `ENABLE_HYPERISLAND_RRO` | `1` | Bật/tắt riêng 2 RRO overlay whitelist cho `miui.systemui.plugin` và `com.android.systemui` |
| `ENABLE_HYPERISLAND_LIVE_UPDATES` | `1` | Tự động cấp quyền Android 17 Live Updates (`POST_PROMOTED_NOTIFICATIONS`) cho các app Global/VN đã cài |
| `HYPERISLAND_GLOW_SHADER` | `0` | *(Thử nghiệm / Opt-in)* Ép bật `debug.shader.island_glow.supported=true` (`0` = giữ mặc định ROM) |
| `HYPERISLAND_REDUCE_DEBUG_OVERHEAD` | `0` | *(Thử nghiệm / Opt-in)* Ghi đè `feature.island.debug=false` (`0` = giữ mặc định ROM) |
| `HYPERISLAND_MEDIA_TIMEOUT_MS` | `0` | *(Tùy chọn)* Ghi đè timeout Media Island theo ms (`0` = dùng mặc định ROM + RRO `config_extra_timeout_media_whitelist`) |
| `ISLAND_BRIDGE_MODE` | `auto` | Chế độ cầu nối thông báo lên HyperIsland: `auto` (tự cài built-in Bridge sau khi boot, tự nhường nếu có HyperBridge), `builtin`, `hyperbridge`, hoặc `off` |
| `ISLAND_BRIDGE_APPS` | `""` | Danh sách gói app bổ sung (phân cách bằng dấu phẩy) muốn đưa qua built-in HyperIsland Bridge |
| `ENABLE_MOD_DEVICE_GLOBAL` | `0` | Tùy chọn giả lập `ro.product.mod_device=<device>_global` cho thanh Google Search Bar trong Flutter UI *(kiểm tra kỹ màn hình phụ/Camera khi bật)* |
| `ENABLE_DEBLOAT_TIER1` | `0` | Tự động chạy Debloat Tầng 1 một lần duy nhất + tự tạo script khôi phục tại `/sdcard/Download/hyperos4_cn_globalizer_backup/` |
| `ENABLE_DEBLOAT_TIER2` | `0` | Tự động vô hiệu hóa Tầng 2 (XiaoAI, Mi Browser, App Vault...) một lần duy nhất |
| `ENABLE_DISABLE_OTA` | `0` | Tắt `com.android.updater` và các cờ tự cập nhật OTA |

---

## Tự build từ mã nguồn / Build from Source

```bash
bash build.sh
# Output:
#   dist/hyperos4-cn-globalizer-v1.3.0.zip
#   dist/hyperos4-cn-globalizer-v1.3.0.zip.sha256
```

---

## Gỡ cài đặt & Hoàn nguyên / Uninstall & Rollback

- **Module:** Tắt hoặc gỡ **HyperOS 4 CN Globalizer** trong KernelSU Manager rồi khởi động lại máy. `uninstall.sh` sẽ tự dừng `cts_keeper.sh`, gỡ sạch `IslandBridgeService` khỏi `enabled_notification_listeners` (giữ nguyên các listener khác), và trả các khóa điều hướng về mặc định HyperOS; toàn bộ bind-mount & overlayfs systemless tự biến mất 100%.
- **Debloat / OTA:** Chạy `sh scripts/restore_debloat.sh` (hoặc `/sdcard/Download/hyperos4_cn_globalizer_backup/restore_debloat.sh`) và `sh scripts/restore_ota.sh`.

---

## Cấu trúc dự án / Project Layout

```text
hyperos4-cn-globalizer/
├── build.sh                           # Biên dịch hook ARM64 + RRO APKs + Bridge APK + đóng gói .zip + SHA256
├── update.json                        # KernelSU Manager auto-update manifest
├── CHANGELOG.md
├── .github/workflows/release.yml      # CI kiểm tra cú pháp + biên dịch NDK/aapt2/d8 + phát hành GitHub Release
├── native/
│   ├── ask_gemini_hook.c              # Native runtime hook (Ask Gemini, Unified Search, in-process mod_device)
│   ├── gen_gemini_icons.py            # Pure-Python generator tạo icon Gemini 4 cánh sắc nét (sáng/tối)
│   └── README.md
├── overlay/
│   ├── AndroidManifest.xml            # Pure-AOSP static RRO targetPackage="android" (ContextualSearch)
│   ├── res/values/config.xml          # config_defaultContextualSearchPackageName -> Google App
│   ├── island_plugin/                 # Static RRO targetPackage="miui.systemui.plugin" (Global/VN HyperIsland)
│   ├── island_systemui/               # Static RRO targetPackage="com.android.systemui" (Media/Timeout/AOD)
│   ├── build_rro.py                   # aapt2 + pure-Python APK Signature Scheme v2 multi-RRO builder
│   └── README.md
├── bridge/
│   ├── AndroidManifest.xml            # Minimal NotificationListenerService APK (zero Gradle, zero LSPosed)
│   ├── src/.../IslandBridgeService.java # Event-driven Universal Notification -> HyperIsland Bridge
│   ├── privapp-permissions-hyperos-island-bridge.xml
│   ├── build_bridge.py                # javac + d8 + aapt2 + APK v2 builder (supports Android & CI)
│   └── README.md
├── module/
│   ├── module.prop / config.prop
│   ├── customize.sh                   # Kiểm tra ARM64, giữ config.prop, gọi ELF64 dynamic patcher
│   ├── patch_hyperos_lib.sh           # Pure-BusyBox ELF64 ARM64 PAC+BTI patcher + DT_NEEDED injector
│   ├── post-fs-data.sh                # Systemless mounts (/system_ext/lib64, /vendor/overlay, /product/*)
│   ├── service.sh                     # Direct-Boot-safe init (Gemini, CTS, Discover, HyperIsland, Debloat, OTA)
│   ├── cts_keeper.sh                  # Android 17 ContextualSearch keeper (CLOCK_MONOTONIC)
│   ├── action.sh                      # Nút Action chẩn đoán trực tiếp trong KernelSU Manager
│   ├── uninstall.sh                   # Dọn dẹp sạch khi gỡ module
│   ├── files/                         # XML mở khóa Google & ContextualSearch
│   └── lists/                         # Danh sách Tier 1, Tier 2 & Protected Packages
└── scripts/                           # Script độc lập cho ADB / Shizuku / Root
```

---

## Disclaimer & License

- Dự án phát hành theo giấy phép [**MIT License**](LICENSE).
- Không chứa hoặc phân phối lại bất kỳ file nhị phân độc quyền nào của Xiaomi hay Google.
- Mọi thao tác can thiệp hệ thống đều mang rủi ro nhất định; hãy đảm bảo bạn đã sao lưu dữ liệu quan trọng trước khi thực hiện.
