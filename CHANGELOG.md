# Changelog

## v1.0.0
- Initial public release tested on **Xiaomi 17 Pro (`pandora`)**, HyperOS `OS4.0.6.0.XBLCNXM` (China ROM, Android 17 / SDK 37, KernelSU 3.4.2).
- **Full Gemini Live & Google Assistant unlock:** strips `cn.google.services` from both `/product` and `/odm`, sets `GOOGLE_BUILD` / `GOOGLE_EXPERIENCE`, Direct-Boot-safe `GsaVoiceInteractionService` binding, Doze + HyperOS Millet exemptions, power button & corner swipe triggers.
- **Native HyperOS 4 Circle to Search:** unlocks Rust `circle_to_search_helper` on bottom navigation bar long-press with a zero-standby-drain `CLOCK_MONOTONIC` Android 17 `ContextualSearch` keeper.
- **Google Discover (-1 screen) & Home Search Bar:** ships a pure-BusyBox ELF64 dynamic patcher (`patch_hyperos_lib.sh`, ARM64 PAC+BTI safe) that patches `MiuiOsBuild_is_global_build` & `MiuiOsBuild_is_international_build` on-device without redistributing any proprietary Xiaomi binaries.
- **Optional Safe Debloat & OTA Blocker:** configurable via `config.prop` (with alternative-IME & protected-package safeguards) plus standalone `scripts/` for ADB / Shizuku (`rish`).
- **KernelSU Manager Action button (`action.sh`):** live health diagnostics and instant config re-apply.
