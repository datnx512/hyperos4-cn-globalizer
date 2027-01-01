package com.hyperos4.cn.globalizer.islandbridge;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.os.Bundle;
import android.os.SystemClock;
import android.provider.Settings;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import android.text.TextUtils;
import android.util.Log;

import org.json.JSONObject;

import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Lightweight, event-driven Notification -> HyperOS 4 HyperIsland Bridge.
 *
 * Translates ongoing navigation, Gemini Live, ride-hailing/delivery, OTT call,
 * timer, and file download notifications from global/VN apps into authentic
 * HyperOS 4 HyperIsland capsules using both:
 *   1. Native HyperOS 4 Focus JSON (miui.focus.param -> param_v2 + param_island)
 *   2. Android 16/17 Promoted Ongoing / Live Updates (setRequestPromotedOngoing)
 *
 * Zero Zygisk/LSPosed required. Automatically yields to HyperBridge
 * (com.d4viddf.hyperbridge) when ISLAND_BRIDGE_MODE=auto and HyperBridge is active.
 */
public final class IslandBridgeService extends NotificationListenerService {
    private static final String TAG = "HyperIslandBridge";
    private static final String CHANNEL_ID = "hyperisland_bridge_live";
    private static final String CHANNEL_NAME = "HyperIsland Live Bridge";
    private static final String HYPERBRIDGE_PKG = "com.d4viddf.hyperbridge";
    private static final int FLAG_PROMOTED_ONGOING = 0x00004000;
    private static final long UPDATE_THROTTLE_MS = 350L;
    private static final int ICON_SIZE_PX = 96;

    private static final Set<String> NAV_PKGS = new HashSet<String>(Arrays.asList(
            "com.google.android.apps.maps",
            "vn.vietmap.live",
            "com.waze"
    ));

    private static final Set<String> GEMINI_PKGS = new HashSet<String>(Arrays.asList(
            "com.google.android.googlequicksearchbox",
            "com.google.android.apps.bard"
    ));

    private static final Set<String> CALL_PKGS = new HashSet<String>(Arrays.asList(
            "com.zing.zalo",
            "org.telegram.messenger",
            "com.facebook.orca",
            "com.whatsapp",
            "com.discord",
            "com.viber.voip",
            "jp.naver.line.android"
    ));

    private static final Set<String> RIDE_DELIVERY_PKGS = new HashSet<String>(Arrays.asList(
            "com.grabtaxi.passenger",
            "com.gsm.customer",
            "xyz.be.customer",
            "com.shopee.vn",
            "com.foody.vn.activity",
            "com.ubercab",
            "com.ubercab.eats"
    ));

    private static final Set<String> DOWNLOAD_PKGS = new HashSet<String>(Arrays.asList(
            "com.android.providers.downloads",
            "com.android.providers.downloads.ui",
            "com.android.chrome",
            "com.android.vending",
            "org.telegram.messenger"
    ));

    private static final Set<String> TIMER_PKGS = new HashSet<String>(Arrays.asList(
            "com.google.android.deskclock"
    ));

    private static final Pattern SHORT_METRIC_PATTERN = Pattern.compile(
            "(\\d+(?:[.,]\\d+)?\\s*(?:km|m|mi|ft|min|mins|phút|giờ|h|s|%)|\\d{1,2}:\\d{2}(?::\\d{2})?)",
            Pattern.CASE_INSENSITIVE
    );

    private final Map<String, Integer> activeBridgeIds = new HashMap<String, Integer>();
    private final Map<String, Long> lastUpdateElapsed = new HashMap<String, Long>();
    private final Map<String, String> lastSignature = new HashMap<String, String>();

    private NotificationManager notifManager;
    private int nextBridgeId = 41000;
    private int fallbackSmallIconRes = 0;
    private Method sysPropGetMethod;
    private Method setRequestPromotedMethod;
    private Method setShortCriticalTextMethod;

    @Override
    public void onCreate() {
        super.onCreate();
        notifManager = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        fallbackSmallIconRes = getResources().getIdentifier("ic_island_bridge", "drawable", getPackageName());
        initReflection();
        ensureChannel();
        Log.i(TAG, "Service created (mode=" + getBridgeMode() + ")");
    }

    @Override
    public void onListenerConnected() {
        super.onListenerConnected();
        if (!isBridgeActive()) {
            cancelAllBridged();
            return;
        }
        try {
            StatusBarNotification[] active = getActiveNotifications();
            if (active != null) {
                for (StatusBarNotification sbn : active) {
                    handleNotificationPosted(sbn);
                }
            }
        } catch (Throwable t) {
            Log.w(TAG, "Initial sync skipped: " + t.getMessage());
        }
    }

    @Override
    public void onListenerDisconnected() {
        super.onListenerDisconnected();
        cancelAllBridged();
    }

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        if (sbn == null) {
            return;
        }
        if (!isBridgeActive()) {
            if (!activeBridgeIds.isEmpty()) {
                cancelAllBridged();
            }
            return;
        }
        handleNotificationPosted(sbn);
    }

    @Override
    public void onNotificationRemoved(StatusBarNotification sbn) {
        if (sbn == null) {
            return;
        }
        String key = sbn.getKey();
        if (key == null) {
            return;
        }
        Integer bridgeId = activeBridgeIds.remove(key);
        lastUpdateElapsed.remove(key);
        lastSignature.remove(key);
        if (bridgeId != null && notifManager != null) {
            try {
                notifManager.cancel(bridgeId.intValue());
            } catch (Throwable ignored) {
            }
        }
    }

    private void handleNotificationPosted(StatusBarNotification sbn) {
        String pkg = sbn.getPackageName();
        String key = sbn.getKey();
        Notification n = sbn.getNotification();
        if (TextUtils.isEmpty(pkg) || TextUtils.isEmpty(key) || n == null) {
            return;
        }

        // Ignore self and HyperBridge
        if (pkg.equals(getPackageName()) || pkg.equals(HYPERBRIDGE_PKG)) {
            return;
        }

        // Ignore group summaries
        if ((n.flags & Notification.FLAG_GROUP_SUMMARY) != 0) {
            return;
        }

        Bundle extras = n.extras != null ? n.extras : new Bundle();

        // Skip notifications that already use native HyperOS Focus or Android 16/17 Promoted Ongoing
        if (extras.containsKey("miui.focus.param")
                || extras.getBoolean("miui.focus.isFocus", false)
                || (n.flags & FLAG_PROMOTED_ONGOING) != 0
                || extras.getBoolean("android.requestPromotedOngoing", false)) {
            cancelIfBridged(key);
            return;
        }

        // Skip media playback notifications (handled natively by HyperOS 4 Media Island)
        if (Notification.CATEGORY_TRANSPORT.equals(n.category)
                || extras.containsKey("android.mediaSession")) {
            cancelIfBridged(key);
            return;
        }

        BridgeSpec spec = classifyAndExtract(sbn, pkg, n, extras);
        if (spec == null) {
            cancelIfBridged(key);
            return;
        }

        long now = SystemClock.elapsedRealtime();
        String sig = spec.category + "|" + spec.pillText + "|" + spec.title + "|" + spec.content + "|" + spec.progress;
        Long prevTime = lastUpdateElapsed.get(key);
        String prevSig = lastSignature.get(key);
        if (sig.equals(prevSig)) {
            return;
        }
        if (prevTime != null && (now - prevTime.longValue()) < UPDATE_THROTTLE_MS && spec.progress < 100) {
            return;
        }

        lastUpdateElapsed.put(key, Long.valueOf(now));
        lastSignature.put(key, sig);

        publishIslandNotification(sbn, pkg, n, spec);
    }

    private BridgeSpec classifyAndExtract(StatusBarNotification sbn, String pkg, Notification n, Bundle extras) {
        boolean ongoing = (n.flags & Notification.FLAG_ONGOING_EVENT) != 0
                || (n.flags & Notification.FLAG_FOREGROUND_SERVICE) != 0;
        String channelId = n.getChannelId() != null ? n.getChannelId() : "";
        String template = extras.getString("android.template", "");
        String title = charSeqToString(extras.getCharSequence(Notification.EXTRA_TITLE));
        String text = charSeqToString(extras.getCharSequence(Notification.EXTRA_TEXT));
        String subText = charSeqToString(extras.getCharSequence(Notification.EXTRA_SUB_TEXT));
        if (TextUtils.isEmpty(title) && TextUtils.isEmpty(text)) {
            return null;
        }

        int progressMax = extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0);
        int progressCur = extras.getInt(Notification.EXTRA_PROGRESS, 0);
        boolean indeterminate = extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false);
        int pct = -1;
        if (progressMax > 0 && !indeterminate && progressCur >= 0) {
            pct = Math.min(100, Math.max(0, (int) ((progressCur * 100L) / progressMax)));
        }

        boolean usesChronometer = extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER, false);
        boolean isCustomApp = getCustomBridgeApps().contains(pkg);

        // 1. Gemini Live active conversation
        if (GEMINI_PKGS.contains(pkg)) {
            boolean isLiveChannel = channelId.toLowerCase(Locale.US).contains("convmode")
                    || title.toLowerCase(Locale.US).contains("gemini")
                    || text.toLowerCase(Locale.US).contains("gemini live");
            if (ongoing && isLiveChannel) {
                return new BridgeSpec(
                        "gemini",
                        "Live",
                        TextUtils.isEmpty(title) ? "Live with Gemini" : title,
                        TextUtils.isEmpty(text) ? "Tap to return to Gemini Live" : text,
                        "#FF4E8CFF",
                        -1,
                        usesChronometer
                );
            }
            return null;
        }

        // 2. Turn-by-turn Navigation (Google Maps, Vietmap Live, Waze)
        if (NAV_PKGS.contains(pkg)) {
            if (!ongoing && !Notification.CATEGORY_NAVIGATION.equals(n.category)) {
                return null;
            }
            String pill = extractShortMetric(title, text, subText, "Nav");
            return new BridgeSpec(
                    "navigation",
                    pill,
                    TextUtils.isEmpty(title) ? getAppLabel(pkg) : title,
                    TextUtils.isEmpty(text) ? subText : text,
                    "#FF2E9AFE",
                    pct,
                    false
            );
        }

        // 3. OTT Voice / Video Calls (Zalo, Telegram, Messenger, WhatsApp, Discord...)
        if (CALL_PKGS.contains(pkg)) {
            boolean isCall = Notification.CATEGORY_CALL.equals(n.category)
                    || template.contains("CallStyle")
                    || (ongoing && usesChronometer);
            if (isCall) {
                String pill = extractShortMetric(text, title, subText, "Call");
                return new BridgeSpec(
                        "call",
                        pill,
                        TextUtils.isEmpty(title) ? getAppLabel(pkg) : title,
                        TextUtils.isEmpty(text) ? "Active call" : text,
                        "#FF1DB954",
                        -1,
                        usesChronometer
                );
            }
        }

        // 4. Ride-hailing & Delivery (Grab, Xanh SM / GSM, Be, Shopee, Uber...)
        if (RIDE_DELIVERY_PKGS.contains(pkg)) {
            if (!ongoing && pct < 0) {
                return null;
            }
            String pill = pct >= 0 ? (pct + "%") : extractShortMetric(title, text, subText, getShortAppTag(pkg));
            return new BridgeSpec(
                    "delivery",
                    pill,
                    TextUtils.isEmpty(title) ? getAppLabel(pkg) : title,
                    TextUtils.isEmpty(text) ? subText : text,
                    "#FF00B14F",
                    pct,
                    false
            );
        }

        // 5. File Downloads & Transfers (determinate progress bar)
        if ((DOWNLOAD_PKGS.contains(pkg) || isCustomApp) && pct >= 0 && pct < 100) {
            return new BridgeSpec(
                    "progress",
                    pct + "%",
                    TextUtils.isEmpty(title) ? getAppLabel(pkg) : title,
                    TextUtils.isEmpty(text) ? (pct + "%") : text,
                    "#FF3482FF",
                    pct,
                    false
            );
        }

        // 6. Timers / Chronometers & User-configured custom apps
        if ((TIMER_PKGS.contains(pkg) || isCustomApp) && (ongoing || usesChronometer || pct >= 0)) {
            String pill = pct >= 0 ? (pct + "%") : extractShortMetric(title, text, subText, getShortAppTag(pkg));
            return new BridgeSpec(
                    "live",
                    pill,
                    TextUtils.isEmpty(title) ? getAppLabel(pkg) : title,
                    TextUtils.isEmpty(text) ? subText : text,
                    "#FF3482FF",
                    pct,
                    usesChronometer
            );
        }

        return null;
    }

    private void publishIslandNotification(StatusBarNotification sbn, String pkg, Notification src, BridgeSpec spec) {
        if (notifManager == null) {
            return;
        }
        try {
            ensureChannel();
            Integer bridgeId = activeBridgeIds.get(sbn.getKey());
            if (bridgeId == null) {
                bridgeId = Integer.valueOf(nextBridgeId++);
                activeBridgeIds.put(sbn.getKey(), bridgeId);
            }

            Icon pillIcon = resolveSourceIcon(pkg, src);
            Notification.Builder builder = new Notification.Builder(this, CHANNEL_ID)
                    .setContentTitle(spec.title)
                    .setContentText(spec.content)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setVisibility(Notification.VISIBILITY_PUBLIC)
                    .setCategory(src.category != null ? src.category : Notification.CATEGORY_STATUS)
                    .setWhen(src.when > 0 ? src.when : System.currentTimeMillis());

            if (spec.usesChronometer) {
                builder.setUsesChronometer(true);
            }

            if (fallbackSmallIconRes != 0) {
                builder.setSmallIcon(fallbackSmallIconRes);
            } else if (pillIcon != null) {
                builder.setSmallIcon(pillIcon);
            }

            if (pillIcon != null) {
                builder.setLargeIcon(pillIcon);
            }

            if (spec.progress >= 0) {
                builder.setProgress(100, spec.progress, false);
            }

            PendingIntent contentIntent = src.contentIntent;
            if (contentIntent != null) {
                builder.setContentIntent(contentIntent);
            }

            if (src.actions != null) {
                int added = 0;
                for (Notification.Action act : src.actions) {
                    if (act != null && !TextUtils.isEmpty(act.title) && act.actionIntent != null) {
                        builder.addAction(act);
                        added++;
                        if (added >= 2) {
                            break;
                        }
                    }
                }
            }

            // Engine A: Android 16/17 Promoted Ongoing / Live Updates (via safe reflection)
            applyAndroid17LiveUpdate(builder, spec.pillText);

            // Engine B: Native HyperOS 4 miui.focus.param (param_v2 + param_island)
            Bundle focusExtras = buildHyperIslandExtras(spec, pillIcon);
            builder.addExtras(focusExtras);

            notifManager.notify(bridgeId.intValue(), builder.build());
        } catch (Throwable t) {
            Log.w(TAG, "Failed to publish island for " + pkg + ": " + t.getMessage());
        }
    }

    private Bundle buildHyperIslandExtras(BridgeSpec spec, Icon pillIcon) {
        Bundle extras = new Bundle();
        try {
            JSONObject root = new JSONObject();
            JSONObject paramV2 = new JSONObject();
            paramV2.put("protocol", 1);
            paramV2.put("business", "hyperos4_island_bridge_" + spec.category);
            paramV2.put("ticker", truncate(spec.title, 28));
            paramV2.put("tickerPic", "miui.focus.pic_ticker_pic");
            paramV2.put("aodTitle", truncate(spec.pillText, 12));
            paramV2.put("aodPic", "miui.focus.pic_liveupdate");
            paramV2.put("scene", "template_v2");
            paramV2.put("enableFloat", false);
            paramV2.put("updatable", true);
            paramV2.put("islandFirstFloat", false);

            JSONObject picRef = new JSONObject();
            picRef.put("type", 1);
            picRef.put("pic", "miui.focus.pic_liveupdate");

            JSONObject leftArea = new JSONObject();
            leftArea.put("type", 1);
            leftArea.put("picInfo", picRef);

            JSONObject rightText = new JSONObject();
            rightText.put("title", truncate(spec.pillText, 12));

            JSONObject rightArea = new JSONObject();
            rightArea.put("type", 2);
            rightArea.put("textInfo", rightText);

            JSONObject bigIsland = new JSONObject();
            bigIsland.put("imageTextInfoLeft", leftArea);
            bigIsland.put("imageTextInfoRight", rightArea);

            JSONObject smallIsland = new JSONObject();
            smallIsland.put("picInfo", picRef);

            JSONObject paramIsland = new JSONObject();
            paramIsland.put("islandProperty", 2);
            paramIsland.put("highlightColor", spec.accentHex);
            paramIsland.put("bigIslandArea", bigIsland);
            paramIsland.put("smallIslandArea", smallIsland);

            JSONObject baseInfo = new JSONObject();
            baseInfo.put("type", 1);
            baseInfo.put("title", truncate(spec.title, 48));
            baseInfo.put("content", truncate(spec.content, 80));

            paramV2.put("param_island", paramIsland);
            paramV2.put("baseInfo", baseInfo);
            paramV2.put("picInfo", picRef);

            if (spec.progress >= 0) {
                JSONObject progressInfo = new JSONObject();
                progressInfo.put("progress", spec.progress);
                progressInfo.put("colorProgress", spec.accentHex);
                paramV2.put("progressInfo", progressInfo);
            }

            root.put("param_v2", paramV2);
            extras.putString("miui.focus.param", root.toString());
            extras.putBoolean("miui.focus.isFocus", true);
            extras.putBoolean("miui.focus.isPromoted", true);
            extras.putBoolean("android.requestPromotedOngoing", true);

            if (pillIcon != null) {
                Bundle pics = new Bundle();
                pics.putParcelable("miui.focus.pic_liveupdate", pillIcon);
                pics.putParcelable("miui.focus.pic_ticker_pic", pillIcon);
                extras.putBundle("miui.focus.pics", pics);
            }
        } catch (Throwable t) {
            Log.w(TAG, "JSON payload error: " + t.getMessage());
        }
        return extras;
    }

    private Icon resolveSourceIcon(String pkg, Notification src) {
        try {
            Icon large = src.getLargeIcon();
            if (large != null) {
                Drawable d = large.loadDrawable(this);
                if (d != null) {
                    return Icon.createWithBitmap(drawableToBitmap(d));
                }
            }
        } catch (Throwable ignored) {
        }

        try {
            Drawable appIcon = getPackageManager().getApplicationIcon(pkg);
            if (appIcon != null) {
                return Icon.createWithBitmap(drawableToBitmap(appIcon));
            }
        } catch (Throwable ignored) {
        }

        try {
            Icon small = src.getSmallIcon();
            if (small != null) {
                return small;
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static Bitmap drawableToBitmap(Drawable drawable) {
        Bitmap bmp = Bitmap.createBitmap(ICON_SIZE_PX, ICON_SIZE_PX, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bmp);
        drawable.setBounds(0, 0, ICON_SIZE_PX, ICON_SIZE_PX);
        drawable.draw(canvas);
        return bmp;
    }

    private void ensureChannel() {
        if (notifManager == null) {
            return;
        }
        NotificationChannel ch = new NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_DEFAULT
        );
        ch.setSound(null, null);
        ch.enableVibration(false);
        ch.setShowBadge(false);
        ch.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        notifManager.createNotificationChannel(ch);
    }

    private void cancelIfBridged(String key) {
        Integer bridgeId = activeBridgeIds.remove(key);
        lastUpdateElapsed.remove(key);
        lastSignature.remove(key);
        if (bridgeId != null && notifManager != null) {
            try {
                notifManager.cancel(bridgeId.intValue());
            } catch (Throwable ignored) {
            }
        }
    }

    private void cancelAllBridged() {
        if (notifManager != null) {
            for (Integer id : activeBridgeIds.values()) {
                try {
                    notifManager.cancel(id.intValue());
                } catch (Throwable ignored) {
                }
            }
        }
        activeBridgeIds.clear();
        lastUpdateElapsed.clear();
        lastSignature.clear();
    }

    private boolean isBridgeActive() {
        String mode = getBridgeMode();
        if ("off".equals(mode) || "hyperbridge".equals(mode)) {
            return false;
        }
        if ("builtin".equals(mode)) {
            return true;
        }
        // mode == "auto": yield cleanly if HyperBridge is installed and enabled as notification listener
        return !isHyperBridgeEnabled();
    }

    private String getBridgeMode() {
        String val = getSystemProp("ro.hyperos.island_bridge_mode", "auto").trim().toLowerCase(Locale.US);
        if (TextUtils.isEmpty(val)) {
            return "auto";
        }
        return val;
    }

    private Set<String> getCustomBridgeApps() {
        Set<String> set = new HashSet<String>();
        String raw = getSystemProp("ro.hyperos.island_bridge_apps", "");
        if (!TextUtils.isEmpty(raw)) {
            String[] parts = raw.split(",");
            for (String p : parts) {
                String trimmed = p.trim();
                if (!TextUtils.isEmpty(trimmed)) {
                    set.add(trimmed);
                }
            }
        }
        return set;
    }

    private boolean isHyperBridgeEnabled() {
        try {
            getPackageManager().getPackageInfo(HYPERBRIDGE_PKG, 0);
        } catch (Throwable notInstalled) {
            return false;
        }
        try {
            String listeners = Settings.Secure.getString(getContentResolver(), "enabled_notification_listeners");
            return listeners != null && listeners.contains(HYPERBRIDGE_PKG);
        } catch (Throwable ignored) {
            return false;
        }
    }

    private void initReflection() {
        try {
            Class<?> sp = Class.forName("android.os.SystemProperties");
            sysPropGetMethod = sp.getMethod("get", String.class, String.class);
        } catch (Throwable ignored) {
        }
        try {
            setRequestPromotedMethod = Notification.Builder.class.getMethod("setRequestPromotedOngoing", boolean.class);
        } catch (Throwable ignored) {
        }
        try {
            setShortCriticalTextMethod = Notification.Builder.class.getMethod("setShortCriticalText", String.class);
        } catch (Throwable ignored) {
        }
    }

    private String getSystemProp(String key, String defVal) {
        if (sysPropGetMethod != null) {
            try {
                Object res = sysPropGetMethod.invoke(null, key, defVal);
                if (res instanceof String) {
                    return (String) res;
                }
            } catch (Throwable ignored) {
            }
        }
        return defVal;
    }

    private void applyAndroid17LiveUpdate(Notification.Builder builder, String pillText) {
        if (setRequestPromotedMethod != null) {
            try {
                setRequestPromotedMethod.invoke(builder, Boolean.TRUE);
            } catch (Throwable ignored) {
            }
        }
        if (setShortCriticalTextMethod != null && !TextUtils.isEmpty(pillText)) {
            try {
                setShortCriticalTextMethod.invoke(builder, truncate(pillText, 12));
            } catch (Throwable ignored) {
            }
        }
    }

    private String getAppLabel(String pkg) {
        try {
            PackageManager pm = getPackageManager();
            ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
            CharSequence label = pm.getApplicationLabel(ai);
            if (!TextUtils.isEmpty(label)) {
                return label.toString();
            }
        } catch (Throwable ignored) {
        }
        return pkg;
    }

    private String getShortAppTag(String pkg) {
        String label = getAppLabel(pkg);
        int sp = label.indexOf(' ');
        if (sp > 0 && sp <= 10) {
            return label.substring(0, sp);
        }
        return truncate(label, 10);
    }

    private static String extractShortMetric(String a, String b, String c, String fallback) {
        for (String src : new String[]{a, b, c}) {
            if (TextUtils.isEmpty(src)) {
                continue;
            }
            Matcher m = SHORT_METRIC_PATTERN.matcher(src);
            if (m.find()) {
                return truncate(m.group(1).trim(), 12);
            }
        }
        if (!TextUtils.isEmpty(a)) {
            return truncate(a, 10);
        }
        return fallback;
    }

    private static String charSeqToString(CharSequence cs) {
        return cs == null ? "" : cs.toString().trim();
    }

    private static String truncate(String s, int maxLen) {
        if (s == null) {
            return "";
        }
        String trimmed = s.trim();
        if (trimmed.length() <= maxLen) {
            return trimmed;
        }
        return trimmed.substring(0, Math.max(1, maxLen - 1)) + "\u2026";
    }

    private static final class BridgeSpec {
        final String category;
        final String pillText;
        final String title;
        final String content;
        final String accentHex;
        final int progress;
        final boolean usesChronometer;

        BridgeSpec(String category, String pillText, String title, String content,
                   String accentHex, int progress, boolean usesChronometer) {
            this.category = category;
            this.pillText = pillText;
            this.title = title;
            this.content = content;
            this.accentHex = accentHex;
            this.progress = progress;
            this.usesChronometer = usesChronometer;
        }
    }
}
