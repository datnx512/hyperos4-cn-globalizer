/*
 * HyperOS 4 CN Globalizer - Native "Ask Gemini" Runtime Hook for MiuiHome
 * =======================================================================
 * Loaded automatically into com.miui.home via DT_NEEDED injected into the
 * systemless overlay copy of /system_ext/lib64/libhyper_os_system_public.so.
 *
 * Strictly scoped to process "com.miui.home" only; exits immediately in all
 * other processes with zero side effects.
 *
 * Performs three signature-safe runtime transformations without touching
 * /product/priv-app/MiuiHome/MiuiHome.apk on disk:
 *   1. Patches "Ask XiaoAi" -> "Ask Gemini" & "Hỏi XiaoAi" -> "Hỏi Gemini"
 *      in Dart AOT _kDartIsolateSnapshotData (private CoW RAM pages).
 *   2. Replaces super_xiaoai_indicator_icon[_dark].webp via AAssetManager
 *      PLT/GOT hooks on libhyper_os_flutter.so with embedded Gemini sparkle PNGs.
 *   3. Intercepts Service_start_service[_common] calls targeting
 *      com.miui.voiceassist / VoiceService in libapp_launcher.so and launches
 *      Google Gemini natively via Scene_start_activity + intent_parse_uri.
 */

#define _GNU_SOURCE
#include <android/log.h>
#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <link.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/system_properties.h>
#include <sys/types.h>
#include <unistd.h>

#include "gemini_icons.h"

#define LOG_TAG "HyperOSAskGemini"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

/* =========================================================================
 * Virtual AAsset objects (zero heap alloc, pointer-identity safe)
 * ========================================================================= */
typedef struct {
    const unsigned char *data;
    size_t len;
} VirtualAsset;

static const VirtualAsset g_asset_light = {
    .data = kGeminiIconLightPng,
    .len  = sizeof(kGeminiIconLightPng),
};

static const VirtualAsset g_asset_dark = {
    .data = kGeminiIconDarkPng,
    .len  = sizeof(kGeminiIconDarkPng),
};

static inline const VirtualAsset *as_virtual_asset(const void *asset) {
    if (asset == (const void *)&g_asset_light) return &g_asset_light;
    if (asset == (const void *)&g_asset_dark)  return &g_asset_dark;
    return NULL;
}

/* =========================================================================
 * Function pointer typedefs for Android & HyperOS native APIs
 * ========================================================================= */
typedef void *(*fn_AAssetManager_open)(void *mgr, const char *filename, int mode);
typedef void (*fn_AAsset_close)(void *asset);
typedef off_t (*fn_AAsset_getLength)(void *asset);
typedef const void *(*fn_AAsset_getBuffer)(void *asset);
typedef int (*fn_AAsset_isAllocated)(void *asset);

typedef void *(*fn_dlsym)(void *handle, const char *symbol);
typedef void *(*fn_dlopen)(const char *filename, int flag);
typedef void *(*fn_android_dlopen_ext)(const char *filename, int flag, const void *extinfo);
typedef int (*fn_system_property_get)(const char *name, char *value);

/* HyperOS Rust FFI ABI (verified on OS4.0.6.0.XBLCNXM / Android 17 ARM64) */
typedef struct {
    const char *ptr;
    size_t len;
} RustStr;

typedef struct {
    uint8_t tag;      /* 0 = Ok, 1 = Err */
    uint8_t pad[7];
    void *ptr;        /* Ok(Intent*) or Err payload */
    uint64_t r1;
    uint64_t r2;
    uint64_t r3;
} HyperResult40;      /* 40 bytes -> returned via x8 sret in AAPCS64 */

typedef struct {
    uint8_t is_none;  /* 0 = Some(&str), 1 = None */
    uint8_t pad[7];
    const char *ptr;
    size_t len;
} HyperOptStr24;      /* 24 bytes -> returned via x8 sret in AAPCS64 */

typedef RustStr (*fn_Aim_get_str)(void *aim);
typedef RustStr (*fn_ComponentName_get_str)(void *comp);
typedef HyperOptStr24 (*fn_Intent_get_opt_str)(void *intent);
typedef void *(*fn_Intent_get_component)(void *intent);
typedef int32_t (*fn_Service_start_service)(void *aim, void *shared_runtime);
typedef int32_t (*fn_Service_start_service_common)(void *aim, void *shared_runtime, int32_t flag);

typedef HyperResult40 (*fn_intent_parse_uri)(const char *uri, size_t len, int32_t flags);
typedef void (*fn_Intent_add_flags)(void *intent, int32_t flags);
typedef void (*fn_Intent_drop)(void *intent);
typedef HyperResult40 (*fn_Scene_start_activity)(
    void *shared_runtime,
    void *intent,
    uint64_t no_options_flag,
    void *options_unused,
    const char *calling_str,
    size_t calling_len,
    int32_t user_id,
    void *options_bundle
);

/* Saved originals */
static fn_AAssetManager_open   g_orig_AAssetManager_open   = NULL;
static fn_AAsset_close         g_orig_AAsset_close         = NULL;
static fn_AAsset_getLength     g_orig_AAsset_getLength     = NULL;
static fn_AAsset_getBuffer     g_orig_AAsset_getBuffer     = NULL;
static fn_AAsset_isAllocated   g_orig_AAsset_isAllocated   = NULL;
static fn_dlsym                g_orig_dlsym                = NULL;
static fn_dlopen               g_orig_dlopen               = NULL;
static fn_android_dlopen_ext   g_orig_android_dlopen_ext   = NULL;
static fn_system_property_get  g_orig_system_property_get  = NULL;

static fn_Service_start_service        g_orig_Service_start_service        = NULL;
static fn_Service_start_service_common g_orig_Service_start_service_common = NULL;
static fn_Scene_start_activity         g_orig_Scene_start_activity         = NULL;

static pthread_mutex_t g_hook_lock = PTHREAD_MUTEX_INITIALIZER;
static bool g_flutter_hooked   = false;
static bool g_launcher_hooked  = false;
static bool g_sys_hooked       = false;
static bool g_snapshot_patched = false;
static bool g_ask_gemini_enabled = true;
static bool g_discover_enabled   = true;

/* =========================================================================
 * Helper: Safe byte-pattern search & CoW page patching
 * ========================================================================= */
static bool ends_with(const char *str, const char *suffix) {
    if (!str || !suffix) return false;
    size_t slen = strlen(str);
    size_t xlen = strlen(suffix);
    if (xlen > slen) return false;
    return memcmp(str + (slen - xlen), suffix, xlen) == 0;
}

static bool patch_cow_bytes(void *addr, const void *repl, size_t len) {
    long page_size = sysconf(_SC_PAGESIZE);
    if (page_size <= 0) page_size = 4096;
    uintptr_t start = (uintptr_t)addr & ~((uintptr_t)page_size - 1);
    uintptr_t end   = ((uintptr_t)addr + len + (uintptr_t)page_size - 1) & ~((uintptr_t)page_size - 1);
    size_t mlen = (size_t)(end - start);

    if (mprotect((void *)start, mlen, PROT_READ | PROT_WRITE) != 0) {
        LOGE("mprotect RW failed at %p (errno=%d)", (void *)start, errno);
        return false;
    }
    memcpy(addr, repl, len);
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    mprotect((void *)start, mlen, PROT_READ);
    return true;
}

static int replace_all_in_range(
    uint8_t *base,
    size_t size,
    const uint8_t *pat,
    const uint8_t *repl,
    size_t pat_len
) {
    if (!base || size < pat_len || pat_len == 0) return 0;
    int count = 0;
    uint8_t *p = base;
    uint8_t *end = base + size;
    while (p + pat_len <= end) {
        uint8_t *hit = (uint8_t *)memmem(p, (size_t)(end - p), pat, pat_len);
        if (!hit) break;
        if (patch_cow_bytes(hit, repl, pat_len)) {
            count++;
        }
        p = hit + pat_len;
    }
    return count;
}

/* Locate mapped readable region [seg_start, seg_end) containing target_ptr */
static bool find_mapping_for_ptr(const void *ptr, uintptr_t *out_start, uintptr_t *out_end) {
    FILE *fp = fopen("/proc/self/maps", "r");
    if (!fp) return false;
    uintptr_t target = (uintptr_t)ptr;
    char line[512];
    bool found = false;
    while (fgets(line, sizeof(line), fp)) {
        unsigned long long s = 0, e = 0;
        char perms[8] = {0};
        if (sscanf(line, "%llx-%llx %7s", &s, &e, perms) == 3) {
            if (target >= (uintptr_t)s && target < (uintptr_t)e && perms[0] == 'r') {
                *out_start = (uintptr_t)s;
                *out_end = (uintptr_t)e;
                found = true;
                break;
            }
        }
    }
    fclose(fp);
    return found;
}

/* Patch Dart AOT snapshot strings ("Ask XiaoAi" & "Hỏi XiaoAi") in private CoW RAM */
static void patch_dart_snapshot_region(const void *snapshot_ptr) {
    if (!snapshot_ptr) return;
    pthread_mutex_lock(&g_hook_lock);
    if (g_snapshot_patched) {
        pthread_mutex_unlock(&g_hook_lock);
        return;
    }

    uintptr_t seg_start = 0, seg_end = 0;
    if (!find_mapping_for_ptr(snapshot_ptr, &seg_start, &seg_end)) {
        pthread_mutex_unlock(&g_hook_lock);
        return;
    }

    uint8_t *scan_base = (uint8_t *)snapshot_ptr;
    size_t scan_size = (size_t)(seg_end - (uintptr_t)snapshot_ptr);

    /* English: Dart OneByteString(len=10) header 0x94 + "Ask XiaoAi" -> "Ask Gemini" */
    static const uint8_t pat_en[]  = { 0x94, 'A','s','k',' ','X','i','a','o','A','i' };
    static const uint8_t repl_en[] = { 0x94, 'A','s','k',' ','G','e','m','i','n','i' };

    /* Vietnamese: Dart TwoByteString(len=10) header 0x95 + UTF-16LE "Hỏi XiaoAi" -> "Hỏi Gemini" */
    static const uint8_t pat_vi[] = {
        0x95,
        'H', 0x00, 0xcf, 0x1e, 'i', 0x00, ' ', 0x00,
        'X', 0x00, 'i', 0x00, 'a', 0x00, 'o', 0x00, 'A', 0x00, 'i', 0x00
    };
    static const uint8_t repl_vi[] = {
        0x95,
        'H', 0x00, 0xcf, 0x1e, 'i', 0x00, ' ', 0x00,
        'G', 0x00, 'e', 0x00, 'm', 0x00, 'i', 0x00, 'n', 0x00, 'i', 0x00
    };

    int n_en = replace_all_in_range(scan_base, scan_size, pat_en, repl_en, sizeof(pat_en));
    int n_vi = replace_all_in_range(scan_base, scan_size, pat_vi, repl_vi, sizeof(pat_vi));

    if (n_en > 0 || n_vi > 0) {
        g_snapshot_patched = true;
        LOGI("Patched Dart AOT snapshot @ %p (en=%d, vi=%d)", snapshot_ptr, n_en, n_vi);
    } else {
        LOGW("Dart snapshot scanned @ %p (%zu bytes) but no Ask XiaoAi string matched",
             snapshot_ptr, scan_size);
    }
    pthread_mutex_unlock(&g_hook_lock);
}

/* =========================================================================
 * Minimal ARM64 ELF64 PLT/GOT Hook Engine (zero external dependencies)
 * ========================================================================= */
typedef struct {
    const char *sym_name;
    void *replacement;
    void **original_out;
} GotHookEntry;

static int patch_got_entries_for_phdr(
    struct dl_phdr_info *info,
    const GotHookEntry *entries,
    size_t num_entries
) {
    const Elf64_Dyn *dyn = NULL;
    for (int i = 0; i < info->dlpi_phnum; i++) {
        if (info->dlpi_phdr[i].p_type == PT_DYNAMIC) {
            dyn = (const Elf64_Dyn *)(info->dlpi_addr + info->dlpi_phdr[i].p_vaddr);
            break;
        }
    }
    if (!dyn) return 0;

    const Elf64_Sym *symtab = NULL;
    const char *strtab = NULL;
    const Elf64_Rela *jmprel = NULL;
    size_t pltrelsz = 0;
    const Elf64_Rela *rela = NULL;
    size_t relasz = 0;

    for (const Elf64_Dyn *d = dyn; d->d_tag != DT_NULL; d++) {
        switch (d->d_tag) {
            case DT_SYMTAB:   symtab   = (const Elf64_Sym *)d->d_un.d_ptr;  break;
            case DT_STRTAB:   strtab   = (const char *)d->d_un.d_ptr;       break;
            case DT_JMPREL:   jmprel   = (const Elf64_Rela *)d->d_un.d_ptr; break;
            case DT_PLTRELSZ: pltrelsz = (size_t)d->d_un.d_val;             break;
            case DT_RELA:     rela     = (const Elf64_Rela *)d->d_un.d_ptr; break;
            case DT_RELASZ:   relasz   = (size_t)d->d_un.d_val;             break;
            default: break;
        }
    }
    if (!symtab || !strtab) return 0;

    /* On Android Bionic, DT_SYMTAB/DT_STRTAB/DT_JMPREL may be relative or already relocated. */
    if ((uintptr_t)symtab < info->dlpi_addr) symtab = (const Elf64_Sym *)((uintptr_t)symtab + info->dlpi_addr);
    if ((uintptr_t)strtab < info->dlpi_addr) strtab = (const char *)((uintptr_t)strtab + info->dlpi_addr);
    if (jmprel && (uintptr_t)jmprel < info->dlpi_addr) jmprel = (const Elf64_Rela *)((uintptr_t)jmprel + info->dlpi_addr);
    if (rela   && (uintptr_t)rela   < info->dlpi_addr) rela   = (const Elf64_Rela *)((uintptr_t)rela   + info->dlpi_addr);

    long page_size = sysconf(_SC_PAGESIZE);
    if (page_size <= 0) page_size = 4096;

    const Elf64_Rela *tables[2] = { jmprel, rela };
    size_t counts[2] = {
        jmprel ? (pltrelsz / sizeof(Elf64_Rela)) : 0,
        rela   ? (relasz   / sizeof(Elf64_Rela)) : 0
    };

    int patched = 0;
    for (int t = 0; t < 2; t++) {
        if (!tables[t] || counts[t] == 0) continue;
        for (size_t i = 0; i < counts[t]; i++) {
            uint32_t rtype = ELF64_R_TYPE(tables[t][i].r_info);
            if (rtype != R_AARCH64_JUMP_SLOT && rtype != R_AARCH64_GLOB_DAT) continue;
            uint32_t sym_idx = ELF64_R_SYM(tables[t][i].r_info);
            const char *name = strtab + symtab[sym_idx].st_name;

            for (size_t k = 0; k < num_entries; k++) {
                if (strcmp(name, entries[k].sym_name) != 0) continue;
                void **got_slot = (void **)(info->dlpi_addr + tables[t][i].r_offset);
                if (*got_slot == entries[k].replacement) continue;

                uintptr_t page = (uintptr_t)got_slot & ~((uintptr_t)page_size - 1);
                if (mprotect((void *)page, (size_t)page_size, PROT_READ | PROT_WRITE) != 0) {
                    LOGE("mprotect GOT failed for %s (errno=%d)", name, errno);
                    continue;
                }
                if (entries[k].original_out && *entries[k].original_out == NULL) {
                    *entries[k].original_out = *got_slot;
                }
                *got_slot = entries[k].replacement;
                __atomic_thread_fence(__ATOMIC_SEQ_CST);
                /* Keep RELRO page read-only after patching. */
                mprotect((void *)page, (size_t)page_size, PROT_READ);
                patched++;
            }
        }
    }
    return patched;
}

/* Forward declarations for lazy hook installation */
static void install_all_hooks(void);

/* =========================================================================
 * Hook 3: Intercept XiaoAI VoiceService -> Launch Google Gemini natively
 * ========================================================================= */
static bool rust_str_contains(RustStr s, const char *needle) {
    if (!s.ptr || s.len == 0 || !needle) return false;
    size_t nlen = strlen(needle);
    if (nlen == 0 || nlen > s.len) return false;
    return memmem(s.ptr, s.len, needle, nlen) != NULL;
}

static bool is_xiaoai_voice_target(void *aim) {
    if (!aim) return false;
    static fn_Aim_get_str fn_get_pkg  = NULL;
    static fn_Aim_get_str fn_get_comp = NULL;
    if (!fn_get_pkg || !fn_get_comp) {
        fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
        void *svc = dlopen("libhyper_os_service_public.so", RTLD_NOLOAD | RTLD_NOW);
        if (svc) {
            fn_get_pkg  = (fn_Aim_get_str)resolver(svc, "Aim_get_package_name");
            fn_get_comp = (fn_Aim_get_str)resolver(svc, "Aim_get_component_name");
        }
    }
    if (fn_get_pkg) {
        RustStr pkg = fn_get_pkg(aim);
        if (rust_str_contains(pkg, "com.miui.voiceassist")) {
            return true;
        }
    }
    if (fn_get_comp) {
        RustStr comp = fn_get_comp(aim);
        if (rust_str_contains(comp, "VoiceService") ||
            rust_str_contains(comp, "com.xiaomi.voiceassistant")) {
            return true;
        }
    }
    return false;
}

static bool launch_gemini_uri(void *shared_runtime, const char *uri) {
    static fn_intent_parse_uri    fn_parse  = NULL;
    static fn_Intent_add_flags    fn_flags  = NULL;
    static fn_Intent_drop         fn_drop   = NULL;
    static fn_Scene_start_activity fn_start = NULL;

    if (!fn_parse || !fn_flags || !fn_drop || !fn_start) {
        fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
        void *h_intent = dlopen("libhyper_os_intent_public.so", RTLD_NOLOAD | RTLD_NOW);
        void *h_schema = dlopen("libhyper_os_schema_public.so", RTLD_NOLOAD | RTLD_NOW);
        void *h_ui     = dlopen("libhyper_os_ui_public.so",     RTLD_NOLOAD | RTLD_NOW);
        if (h_intent) fn_parse = (fn_intent_parse_uri)resolver(h_intent, "intent_parse_uri");
        if (h_schema) {
            fn_flags = (fn_Intent_add_flags)resolver(h_schema, "Intent_add_flags");
            fn_drop  = (fn_Intent_drop)resolver(h_schema, "Intent_drop");
        }
        if (h_ui) fn_start = (fn_Scene_start_activity)resolver(h_ui, "Scene_start_activity");
    }

    if (!fn_parse || !fn_flags || !fn_drop || !fn_start || !shared_runtime) {
        LOGE("Cannot launch Gemini: missing native symbol (parse=%p flags=%p drop=%p start=%p rt=%p)",
             (void *)fn_parse, (void *)fn_flags, (void *)fn_drop, (void *)fn_start, shared_runtime);
        return false;
    }

    /* URI_INTENT_SCHEME = 1 */
    HyperResult40 parsed = fn_parse(uri, strlen(uri), 1);
    if (parsed.tag != 0 || parsed.ptr == NULL) {
        LOGE("intent_parse_uri failed for %s (tag=%u)", uri, parsed.tag);
        return false;
    }

    void *intent = parsed.ptr;
    /* FLAG_ACTIVITY_NEW_TASK (0x10000000) | FLAG_ACTIVITY_RESET_TASK_IF_NEEDED (0x00200000) */
    fn_flags(intent, 0x10200000);

    fn_Scene_start_activity start_fn = g_orig_Scene_start_activity ? g_orig_Scene_start_activity : fn_start;
    HyperResult40 started = start_fn(
        shared_runtime,
        intent,
        1,                      /* no_options / standard launch (matches 0x54ba50 -> 0xbafdd4) */
        NULL,
        (const char *)1,        /* non-null empty Rust &str */
        0,
        -1,                     /* current user */
        NULL                    /* no ActivityOptions bundle */
    );
    fn_drop(intent);

    if (started.tag == 0) {
        LOGI("Launched Google Gemini via Scene_start_activity (%s)", uri);
        return true;
    }
    LOGW("Scene_start_activity returned err tag=%u for %s", started.tag, uri);
    return false;
}

/* =========================================================================
 * Hook 4: Redirect Home Screen Swipe-Up Global Search -> Unified Search App
 *         (e.g. Pixel Search: Google Web + Local Apps/Contacts/Files/Settings)
 * ========================================================================= */
static bool opt_str_equals(HyperOptStr24 s, const char *lit) {
    if (s.is_none != 0 || !s.ptr || !lit) return false;
    size_t n = strlen(lit);
    return s.len == n && memcmp(s.ptr, lit, n) == 0;
}

static bool rust_str_equals(RustStr s, const char *lit) {
    if (!s.ptr || !lit) return false;
    size_t n = strlen(lit);
    return s.len == n && memcmp(s.ptr, lit, n) == 0;
}

static bool is_swipe_up_global_search(void *intent) {
    if (!intent) return false;
    static fn_Intent_get_opt_str    fn_get_action = NULL;
    static fn_Intent_get_opt_str    fn_get_pkg    = NULL;
    static fn_Intent_get_component  fn_get_comp   = NULL;
    static fn_ComponentName_get_str fn_comp_pkg   = NULL;
    static fn_ComponentName_get_str fn_comp_cls   = NULL;

    if (!fn_get_action || !fn_get_comp) {
        fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
        void *h_schema = dlopen("libhyper_os_schema_public.so", RTLD_NOLOAD | RTLD_NOW);
        if (h_schema) {
            fn_get_action = (fn_Intent_get_opt_str)resolver(h_schema, "Intent_get_action");
            fn_get_pkg    = (fn_Intent_get_opt_str)resolver(h_schema, "Intent_get_package");
            fn_get_comp   = (fn_Intent_get_component)resolver(h_schema, "Intent_get_component");
            fn_comp_pkg   = (fn_ComponentName_get_str)resolver(h_schema, "ComponentName_get_package_name");
            fn_comp_cls   = (fn_ComponentName_get_str)resolver(h_schema, "ComponentName_get_class_name");
        }
    }

    HyperOptStr24 act = { .is_none = 1, .ptr = NULL, .len = 0 };
    if (fn_get_action) {
        act = fn_get_action(intent);
        if (opt_str_equals(act, "android.search.action.GLOBAL_SEARCH") ||
            opt_str_equals(act, "android.intent.action.SEARCH") ||
            opt_str_equals(act, "android.intent.action.WEB_SEARCH")) {
            return true;
        }
    }

    if (fn_get_comp && fn_comp_pkg && fn_comp_cls) {
        void *comp = fn_get_comp(intent);
        if (comp) {
            RustStr cpkg = fn_comp_pkg(comp);
            RustStr ccls = fn_comp_cls(comp);
            if (rust_str_contains(ccls, "GoogleAppGlobalSearchImplicitGateway")) {
                return true;
            }
            /* Match swipe-up SearchActivity while preserving direct Google App icon tap (ACTION_MAIN) */
            if (rust_str_equals(cpkg, "com.google.android.googlequicksearchbox") &&
                rust_str_contains(ccls, "SearchActivity") &&
                !opt_str_equals(act, "android.intent.action.MAIN")) {
                return true;
            }
        }
    }

    if (fn_get_pkg) {
        HyperOptStr24 pkg = fn_get_pkg(intent);
        if (opt_str_equals(pkg, "com.google.android.googlequicksearchbox") &&
            act.is_none != 0) {
            return true;
        }
    }
    return false;
}

static HyperResult40 hook_Scene_start_activity(
    void *shared_runtime,
    void *intent,
    uint64_t no_options_flag,
    void *options_unused,
    const char *calling_str,
    size_t calling_len,
    int32_t user_id,
    void *options_bundle
) {
    char target[PROP_VALUE_MAX] = {0};
    if (__system_property_get("ro.hyperos.swipe_up_search", target) > 0 &&
        target[0] != '\0' &&
        is_swipe_up_global_search(intent)) {
        char uri[256];
        int n = 0;
        if (strchr(target, '/') != NULL) {
            n = snprintf(
                uri, sizeof(uri),
                "intent:#Intent;action=android.intent.action.MAIN;"
                "category=android.intent.category.LAUNCHER;component=%s;end",
                target
            );
        } else {
            n = snprintf(
                uri, sizeof(uri),
                "intent:#Intent;action=android.intent.action.MAIN;"
                "category=android.intent.category.LAUNCHER;package=%s;end",
                target
            );
        }

        if (n > 0 && (size_t)n < sizeof(uri)) {
            static fn_intent_parse_uri fn_parse = NULL;
            static fn_Intent_add_flags fn_flags = NULL;
            static fn_Intent_drop      fn_drop  = NULL;
            if (!fn_parse || !fn_flags || !fn_drop) {
                fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
                void *h_intent = dlopen("libhyper_os_intent_public.so", RTLD_NOLOAD | RTLD_NOW);
                void *h_schema = dlopen("libhyper_os_schema_public.so", RTLD_NOLOAD | RTLD_NOW);
                if (h_intent) fn_parse = (fn_intent_parse_uri)resolver(h_intent, "intent_parse_uri");
                if (h_schema) {
                    fn_flags = (fn_Intent_add_flags)resolver(h_schema, "Intent_add_flags");
                    fn_drop  = (fn_Intent_drop)resolver(h_schema, "Intent_drop");
                }
            }
            if (fn_parse && fn_flags && fn_drop && g_orig_Scene_start_activity) {
                HyperResult40 parsed = fn_parse(uri, (size_t)n, 1);
                if (parsed.tag == 0 && parsed.ptr != NULL) {
                    void *new_intent = parsed.ptr;
                    fn_flags(new_intent, 0x10200000);
                    HyperResult40 res = g_orig_Scene_start_activity(
                        shared_runtime,
                        new_intent,
                        1,
                        NULL,
                        (const char *)1,
                        0,
                        user_id,
                        NULL
                    );
                    fn_drop(new_intent);
                    if (res.tag == 0) {
                        LOGI("Redirected swipe-up search -> %s", target);
                        return res;
                    }
                    LOGW("Unified search app '%s' failed to launch (not installed?), falling back to Google Search", target);
                }
            }
        }
    }

    return g_orig_Scene_start_activity(
        shared_runtime,
        intent,
        no_options_flag,
        options_unused,
        calling_str,
        calling_len,
        user_id,
        options_bundle
    );
}

static bool launch_gemini(void *shared_runtime) {
    char mode[PROP_VALUE_MAX] = {0};
    __system_property_get("ro.hyperos.ask_gemini_mode", mode);

    static const char kUriOverlay[] =
        "intent:#Intent;action=android.intent.action.ASSIST;end";
    static const char kUriApp[] =
        "intent:#Intent;action=android.intent.action.MAIN;"
        "category=android.intent.category.LAUNCHER;"
        "component=com.google.android.apps.bard/.shellapp.BardEntryPointActivity;end";

    if (strcmp(mode, "app") == 0) {
        if (launch_gemini_uri(shared_runtime, kUriApp)) return true;
        return launch_gemini_uri(shared_runtime, kUriOverlay);
    }
    if (launch_gemini_uri(shared_runtime, kUriOverlay)) return true;
    return launch_gemini_uri(shared_runtime, kUriApp);
}

/* =========================================================================
 * Hook 4: Per-process ro.product.mod_device -> <device>_global inside com.miui.home
 * Enables Flutter GoogleOverlaySwipeController (-1 Google Discover) & Search Bar
 * without changing system-wide ro.product.mod_device (keeps rear screen & camera safe).
 * ========================================================================= */
static int hook_system_property_get(const char *name, char *value) {
    int len = g_orig_system_property_get
        ? g_orig_system_property_get(name, value)
        : __system_property_get(name, value);
    if (g_discover_enabled && name && value &&
        strcmp(name, "ro.product.mod_device") == 0 &&
        len > 0 && !ends_with(value, "_global")) {
        if ((size_t)len + 7 < PROP_VALUE_MAX) {
            memcpy(value + len, "_global", 8);
            len += 7;
            static bool logged = false;
            if (!logged) {
                logged = true;
                LOGI("Spoofed ro.product.mod_device -> %s (in-process com.miui.home only)", value);
            }
        }
    }
    return len;
}

static int32_t hook_Service_start_service(void *aim, void *shared_runtime) {
    if (g_ask_gemini_enabled && is_xiaoai_voice_target(aim)) {
        LOGI("Intercepted Service_start_service(com.miui.voiceassist) -> redirecting to Gemini");
        if (launch_gemini(shared_runtime)) {
            return 0;
        }
    }
    return g_orig_Service_start_service ? g_orig_Service_start_service(aim, shared_runtime) : -1;
}

static int32_t hook_Service_start_service_common(void *aim, void *shared_runtime, int32_t flag) {
    if (g_ask_gemini_enabled && is_xiaoai_voice_target(aim)) {
        LOGI("Intercepted Service_start_service_common(com.miui.voiceassist, flag=%d) -> redirecting to Gemini", flag);
        if (launch_gemini(shared_runtime)) {
            return 0;
        }
    }
    return g_orig_Service_start_service_common
        ? g_orig_Service_start_service_common(aim, shared_runtime, flag)
        : -1;
}

/* =========================================================================
 * Hook 2: Replace XiaoAI pill indicator icons via AAssetManager
 * ========================================================================= */
static void *hook_AAssetManager_open(void *mgr, const char *filename, int mode) {
    if (g_ask_gemini_enabled && filename) {
        if (ends_with(filename, "super_xiaoai_indicator_icon.webp")) {
            LOGI("Serving Gemini light sparkle icon for %s", filename);
            return (void *)&g_asset_light;
        }
        if (ends_with(filename, "super_xiaoai_indicator_icon_dark.webp")) {
            LOGI("Serving Gemini dark sparkle icon for %s", filename);
            return (void *)&g_asset_dark;
        }
    }
    if (!g_launcher_hooked || !g_sys_hooked) {
        install_all_hooks();
    }
    return g_orig_AAssetManager_open ? g_orig_AAssetManager_open(mgr, filename, mode) : NULL;
}

static off_t hook_AAsset_getLength(void *asset) {
    const VirtualAsset *va = as_virtual_asset(asset);
    if (va) return (off_t)va->len;
    return g_orig_AAsset_getLength ? g_orig_AAsset_getLength(asset) : 0;
}

static const void *hook_AAsset_getBuffer(void *asset) {
    const VirtualAsset *va = as_virtual_asset(asset);
    if (va) return va->data;
    return g_orig_AAsset_getBuffer ? g_orig_AAsset_getBuffer(asset) : NULL;
}

static int hook_AAsset_isAllocated(void *asset) {
    if (as_virtual_asset(asset)) return 0;
    return g_orig_AAsset_isAllocated ? g_orig_AAsset_isAllocated(asset) : 0;
}

static void hook_AAsset_close(void *asset) {
    if (as_virtual_asset(asset)) return;
    if (g_orig_AAsset_close) g_orig_AAsset_close(asset);
}

/* =========================================================================
 * Hook 1: Intercept _kDartIsolateSnapshotData lookup before Dart deserializes
 * ========================================================================= */
static void *hook_dlsym(void *handle, const char *symbol) {
    void *res = g_orig_dlsym ? g_orig_dlsym(handle, symbol) : dlsym(handle, symbol);
    if (symbol) {
        if ((strcmp(symbol, "_kDartIsolateSnapshotData") == 0 ||
             strcmp(symbol, "kDartIsolateSnapshotData") == 0) && res != NULL) {
            if (g_ask_gemini_enabled) {
                patch_dart_snapshot_region(res);
            }
            if (!g_launcher_hooked || !g_sys_hooked) {
                install_all_hooks();
            }
        } else if (strcmp(symbol, "__system_property_get") == 0 && res != NULL) {
            if (!g_orig_system_property_get) {
                g_orig_system_property_get = (fn_system_property_get)res;
            }
            return (void *)hook_system_property_get;
        } else if (strcmp(symbol, "Service_start_service") == 0 && res != NULL) {
            if (!g_orig_Service_start_service) {
                g_orig_Service_start_service = (fn_Service_start_service)res;
            }
            return (void *)hook_Service_start_service;
        } else if (strcmp(symbol, "Service_start_service_common") == 0 && res != NULL) {
            if (!g_orig_Service_start_service_common) {
                g_orig_Service_start_service_common = (fn_Service_start_service_common)res;
            }
            return (void *)hook_Service_start_service_common;
        } else if (strcmp(symbol, "Scene_start_activity") == 0 && res != NULL) {
            if (!g_orig_Scene_start_activity) {
                g_orig_Scene_start_activity = (fn_Scene_start_activity)res;
            }
            return (void *)hook_Scene_start_activity;
        }
    }
    return res;
}

static void *hook_dlopen(const char *filename, int flag) {
    void *h = g_orig_dlopen ? g_orig_dlopen(filename, flag) : dlopen(filename, flag);
    if (h && filename) {
        if (g_ask_gemini_enabled && strstr(filename, "libapp.so") && !g_snapshot_patched) {
            fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
            void *snap = resolver(h, "_kDartIsolateSnapshotData");
            if (snap) patch_dart_snapshot_region(snap);
        }
        if (!g_sys_hooked || !g_launcher_hooked) {
            install_all_hooks();
        }
    }
    return h;
}

static void *hook_android_dlopen_ext(const char *filename, int flag, const void *extinfo) {
    void *h = g_orig_android_dlopen_ext ? g_orig_android_dlopen_ext(filename, flag, extinfo) : NULL;
    if (h && filename) {
        if (g_ask_gemini_enabled && strstr(filename, "libapp.so") && !g_snapshot_patched) {
            fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
            void *snap = resolver(h, "_kDartIsolateSnapshotData");
            if (snap) patch_dart_snapshot_region(snap);
        }
        if (!g_sys_hooked || !g_launcher_hooked) {
            install_all_hooks();
        }
    }
    return h;
}

/* =========================================================================
 * dl_iterate_phdr discovery & hook installation
 * ========================================================================= */
static int phdr_install_cb(struct dl_phdr_info *info, size_t size, void *data) {
    (void)size;
    (void)data;
    if (!info->dlpi_name || info->dlpi_name[0] == '\0') return 0;

    if (!g_sys_hooked && strstr(info->dlpi_name, "libhyper_os_sys.dylib.so")) {
        const GotHookEntry sys_hooks[] = {
            { "__system_property_get", (void *)hook_system_property_get, (void **)&g_orig_system_property_get },
        };
        int n = patch_got_entries_for_phdr(info, sys_hooks, sizeof(sys_hooks) / sizeof(sys_hooks[0]));
        if (n > 0) {
            g_sys_hooked = true;
            LOGI("Hooked %d GOT entries in %s", n, info->dlpi_name);
        }
    }

    if (!g_flutter_hooked && strstr(info->dlpi_name, "libhyper_os_flutter.so")) {
        const GotHookEntry flutter_hooks[] = {
            { "AAssetManager_open",    (void *)hook_AAssetManager_open,    (void **)&g_orig_AAssetManager_open    },
            { "AAsset_close",          (void *)hook_AAsset_close,          (void **)&g_orig_AAsset_close          },
            { "AAsset_getLength",      (void *)hook_AAsset_getLength,      (void **)&g_orig_AAsset_getLength      },
            { "AAsset_getBuffer",      (void *)hook_AAsset_getBuffer,      (void **)&g_orig_AAsset_getBuffer      },
            { "AAsset_isAllocated",    (void *)hook_AAsset_isAllocated,    (void **)&g_orig_AAsset_isAllocated    },
            { "dlsym",                 (void *)hook_dlsym,                 (void **)&g_orig_dlsym                 },
            { "dlopen",                (void *)hook_dlopen,                (void **)&g_orig_dlopen                },
            { "android_dlopen_ext",    (void *)hook_android_dlopen_ext,    (void **)&g_orig_android_dlopen_ext    },
            { "__system_property_get", (void *)hook_system_property_get,   (void **)&g_orig_system_property_get   },
        };
        int n = patch_got_entries_for_phdr(info, flutter_hooks, sizeof(flutter_hooks) / sizeof(flutter_hooks[0]));
        if (n > 0) {
            g_flutter_hooked = true;
            LOGI("Hooked %d GOT entries in %s", n, info->dlpi_name);
        }
    }

    if (!g_launcher_hooked && strstr(info->dlpi_name, "libapp_launcher.so")) {
        const GotHookEntry launcher_hooks[] = {
            { "Service_start_service",        (void *)hook_Service_start_service,        (void **)&g_orig_Service_start_service        },
            { "Service_start_service_common", (void *)hook_Service_start_service_common, (void **)&g_orig_Service_start_service_common },
            { "Scene_start_activity",         (void *)hook_Scene_start_activity,         (void **)&g_orig_Scene_start_activity         },
            { "__system_property_get",        (void *)hook_system_property_get,          (void **)&g_orig_system_property_get          },
        };
        int n = patch_got_entries_for_phdr(info, launcher_hooks, sizeof(launcher_hooks) / sizeof(launcher_hooks[0]));
        if (n > 0) {
            g_launcher_hooked = true;
            LOGI("Hooked %d GOT entries in %s", n, info->dlpi_name);
        }
    }

    if (g_ask_gemini_enabled && !g_snapshot_patched && strstr(info->dlpi_name, "libapp.so")) {
        fn_dlsym resolver = g_orig_dlsym ? g_orig_dlsym : dlsym;
        void *h = dlopen(info->dlpi_name, RTLD_NOLOAD | RTLD_NOW);
        if (h) {
            void *snap = resolver(h, "_kDartIsolateSnapshotData");
            if (snap) patch_dart_snapshot_region(snap);
        }
    }

    return 0;
}

static void install_all_hooks(void) {
    dl_iterate_phdr(phdr_install_cb, NULL);
}

static bool is_miui_home_process(void) {
    int fd = open("/proc/self/cmdline", O_RDONLY);
    if (fd < 0) return false;
    char buf[128] = {0};
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return false;
    buf[n] = '\0';
    return strcmp(buf, "com.miui.home") == 0;
}

__attribute__((constructor))
static void ask_gemini_hook_init(void) {
    if (!is_miui_home_process()) {
        return;
    }
    char prop_val[PROP_VALUE_MAX] = {0};
    if (__system_property_get("ro.hyperos.ask_gemini_enable", prop_val) > 0 && strcmp(prop_val, "0") == 0) {
        g_ask_gemini_enabled = false;
    }
    prop_val[0] = '\0';
    if (__system_property_get("ro.hyperos.home_discover", prop_val) > 0 && strcmp(prop_val, "0") == 0) {
        g_discover_enabled = false;
    }
    LOGI("Initializing HyperOS Home hook inside com.miui.home (pid=%d, ask_gemini=%d, discover=%d)",
         (int)getpid(), g_ask_gemini_enabled ? 1 : 0, g_discover_enabled ? 1 : 0);
    install_all_hooks();
}
