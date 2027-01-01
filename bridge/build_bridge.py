#!/usr/bin/env python3
"""
Build and v2-sign HyperOSIslandBridge.apk (pure AOSP Notification -> HyperIsland Bridge).

Zero Gradle, zero proprietary dependencies:
  - Compiles IslandBridgeService.java using javac (with Android SDK android.jar if present,
    or self-contained compile-time AOSP API stubs when building natively on Android)
  - Converts ONLY com.hyperos4.cn.globalizer.islandbridge.* bytecode to classes.dex using d8
  - Compiles & links AndroidManifest.xml + res/ using aapt2
  - Packs classes.dex + resources.arsc uncompressed & 4-byte aligned
  - Signs with APK Signature Scheme v2 (reusing overlay/build_rro.py)

Usage:
  python3 bridge/build_bridge.py <output_apk_path>
"""

import glob
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BRIDGE_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ROOT_DIR, "overlay"))

from build_rro import (  # noqa: E402
    _sdk_roots,
    align_and_repack_apk,
    find_aapt2,
    find_framework_jar,
    sign_apk_v2,
)


def find_javac() -> str:
    found = shutil.which("javac")
    if found:
        return found
    for cand in (
        "/data/user/0/com.agy/files/usr/lib/jvm/java-21-openjdk/bin/javac",
        "/data/user/0/com.agy/files/usr/lib/jvm/java-17-openjdk/bin/javac",
        "/usr/lib/jvm/default-java/bin/javac",
    ):
        if os.access(cand, os.X_OK):
            return cand
    raise RuntimeError("javac not found in PATH")


def find_d8() -> str:
    found = shutil.which("d8")
    if found:
        return found
    for sdk in _sdk_roots():
        cands = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "d8")), reverse=True)
        for c in cands:
            if os.access(c, os.X_OK):
                return c
    raise RuntimeError("d8 not found in PATH or Android SDK build-tools")


def find_desktop_android_jar():
    """Return a real JVM-bytecode android.jar if present (CI / desktop SDK), else None."""
    for sdk in _sdk_roots():
        cands = sorted(glob.glob(os.path.join(sdk, "platforms", "android-*", "android.jar")), reverse=True)
        for c in cands:
            if os.path.isfile(c):
                return c
    return None


# Minimal pure-AOSP compile-time stubs used ONLY when building natively on Android
# (where desktop android.jar is absent). Never compiled into classes.dex!
AOSP_STUBS = {
    "android/os/Parcelable.java": """
package android.os;
public interface Parcelable {}
""",
    "android/os/Bundle.java": """
package android.os;
public final class Bundle {
    public Bundle() {}
    public boolean containsKey(String k) { return false; }
    public boolean getBoolean(String k, boolean d) { return d; }
    public String getString(String k, String d) { return d; }
    public CharSequence getCharSequence(String k) { return null; }
    public int getInt(String k, int d) { return d; }
    public void putString(String k, String v) {}
    public void putBoolean(String k, boolean v) {}
    public void putParcelable(String k, Parcelable v) {}
    public void putBundle(String k, Bundle v) {}
}
""",
    "android/os/SystemClock.java": """
package android.os;
public final class SystemClock {
    public static long elapsedRealtime() { return 0L; }
}
""",
    "android/content/ContentResolver.java": """
package android.content;
public class ContentResolver {}
""",
    "android/content/res/Resources.java": """
package android.content.res;
public class Resources {
    public int getIdentifier(String name, String defType, String defPackage) { return 0; }
}
""",
    "android/content/pm/ApplicationInfo.java": """
package android.content.pm;
public class ApplicationInfo {}
""",
    "android/content/pm/PackageInfo.java": """
package android.content.pm;
public class PackageInfo {}
""",
    "android/graphics/Bitmap.java": """
package android.graphics;
public final class Bitmap {
    public enum Config { ARGB_8888 }
    public static Bitmap createBitmap(int w, int h, Config c) { return null; }
}
""",
    "android/graphics/Canvas.java": """
package android.graphics;
public class Canvas {
    public Canvas(Bitmap b) {}
}
""",
    "android/graphics/drawable/Drawable.java": """
package android.graphics.drawable;
import android.graphics.Canvas;
public abstract class Drawable {
    public void setBounds(int l, int t, int r, int b) {}
    public abstract void draw(Canvas c);
}
""",
    "android/graphics/drawable/Icon.java": """
package android.graphics.drawable;
import android.content.Context;
import android.graphics.Bitmap;
import android.os.Parcelable;
public final class Icon implements Parcelable {
    public static Icon createWithBitmap(Bitmap b) { return null; }
    public Drawable loadDrawable(Context c) { return null; }
}
""",
    "android/content/pm/PackageManager.java": """
package android.content.pm;
import android.graphics.drawable.Drawable;
public abstract class PackageManager {
    public static class NameNotFoundException extends Exception {}
    public abstract Drawable getApplicationIcon(String pkg) throws NameNotFoundException;
    public abstract ApplicationInfo getApplicationInfo(String pkg, int flags) throws NameNotFoundException;
    public abstract CharSequence getApplicationLabel(ApplicationInfo info);
    public abstract PackageInfo getPackageInfo(String pkg, int flags) throws NameNotFoundException;
}
""",
    "android/content/Context.java": """
package android.content;
import android.content.pm.PackageManager;
import android.content.res.Resources;
public abstract class Context {
    public static final String NOTIFICATION_SERVICE = "notification";
    public abstract Object getSystemService(String name);
    public abstract Resources getResources();
    public abstract String getPackageName();
    public abstract PackageManager getPackageManager();
    public abstract ContentResolver getContentResolver();
}
""",
    "android/content/ContextWrapper.java": """
package android.content;
import android.content.pm.PackageManager;
import android.content.res.Resources;
public class ContextWrapper extends Context {
    public Object getSystemService(String name) { return null; }
    public Resources getResources() { return null; }
    public String getPackageName() { return null; }
    public PackageManager getPackageManager() { return null; }
    public ContentResolver getContentResolver() { return null; }
}
""",
    "android/app/Service.java": """
package android.app;
import android.content.ContextWrapper;
public abstract class Service extends ContextWrapper {
    public void onCreate() {}
}
""",
    "android/app/PendingIntent.java": """
package android.app;
public final class PendingIntent {}
""",
    "android/net/Uri.java": """
package android.net;
public abstract class Uri {}
""",
    "android/media/AudioAttributes.java": """
package android.media;
public final class AudioAttributes {}
""",
    "android/app/NotificationChannel.java": """
package android.app;
import android.media.AudioAttributes;
import android.net.Uri;
public final class NotificationChannel {
    public NotificationChannel(String id, CharSequence name, int importance) {}
    public void setSound(Uri sound, AudioAttributes attrs) {}
    public void enableVibration(boolean v) {}
    public void setShowBadge(boolean b) {}
    public void setLockscreenVisibility(int vis) {}
}
""",
    "android/app/Notification.java": """
package android.app;
import android.content.Context;
import android.graphics.drawable.Icon;
import android.os.Bundle;
public class Notification {
    public static final int FLAG_ONGOING_EVENT = 0x00000002;
    public static final int FLAG_FOREGROUND_SERVICE = 0x00000040;
    public static final int FLAG_GROUP_SUMMARY = 0x00000200;
    public static final int VISIBILITY_PUBLIC = 1;
    public static final String CATEGORY_CALL = "call";
    public static final String CATEGORY_NAVIGATION = "navigation";
    public static final String CATEGORY_STATUS = "status";
    public static final String CATEGORY_TRANSPORT = "transport";
    public static final String EXTRA_TITLE = "android.title";
    public static final String EXTRA_TEXT = "android.text";
    public static final String EXTRA_SUB_TEXT = "android.subText";
    public static final String EXTRA_PROGRESS = "android.progress";
    public static final String EXTRA_PROGRESS_MAX = "android.progressMax";
    public static final String EXTRA_PROGRESS_INDETERMINATE = "android.progressIndeterminate";
    public static final String EXTRA_SHOW_CHRONOMETER = "android.showChronometer";
    public int flags;
    public long when;
    public String category;
    public Bundle extras;
    public PendingIntent contentIntent;
    public Action[] actions;
    public String getChannelId() { return null; }
    public Icon getLargeIcon() { return null; }
    public Icon getSmallIcon() { return null; }
    public static class Action {
        public CharSequence title;
        public PendingIntent actionIntent;
    }
    public static class Builder {
        public Builder(Context ctx, String channelId) {}
        public Builder setContentTitle(CharSequence t) { return this; }
        public Builder setContentText(CharSequence t) { return this; }
        public Builder setOngoing(boolean o) { return this; }
        public Builder setOnlyAlertOnce(boolean o) { return this; }
        public Builder setVisibility(int v) { return this; }
        public Builder setCategory(String c) { return this; }
        public Builder setWhen(long w) { return this; }
        public Builder setUsesChronometer(boolean b) { return this; }
        public Builder setSmallIcon(int icon) { return this; }
        public Builder setSmallIcon(Icon icon) { return this; }
        public Builder setLargeIcon(Icon icon) { return this; }
        public Builder setProgress(int max, int progress, boolean indeterminate) { return this; }
        public Builder setContentIntent(PendingIntent pi) { return this; }
        public Builder addAction(Action a) { return this; }
        public Builder addExtras(Bundle b) { return this; }
        public Notification build() { return new Notification(); }
    }
}
""",
    "android/app/NotificationManager.java": """
package android.app;
public class NotificationManager {
    public static final int IMPORTANCE_DEFAULT = 3;
    public void createNotificationChannel(NotificationChannel ch) {}
    public void notify(int id, Notification n) {}
    public void cancel(int id) {}
}
""",
    "android/provider/Settings.java": """
package android.provider;
import android.content.ContentResolver;
public final class Settings {
    public static final class Secure {
        public static String getString(ContentResolver cr, String name) { return null; }
    }
}
""",
    "android/service/notification/StatusBarNotification.java": """
package android.service.notification;
import android.app.Notification;
public class StatusBarNotification {
    public String getPackageName() { return null; }
    public String getKey() { return null; }
    public Notification getNotification() { return null; }
}
""",
    "android/service/notification/NotificationListenerService.java": """
package android.service.notification;
import android.app.Service;
public abstract class NotificationListenerService extends Service {
    public void onListenerConnected() {}
    public void onListenerDisconnected() {}
    public void onNotificationPosted(StatusBarNotification sbn) {}
    public void onNotificationRemoved(StatusBarNotification sbn) {}
    public StatusBarNotification[] getActiveNotifications() { return null; }
}
""",
    "android/text/TextUtils.java": """
package android.text;
public class TextUtils {
    public static boolean isEmpty(CharSequence s) { return s == null || s.length() == 0; }
}
""",
    "android/util/Log.java": """
package android.util;
public final class Log {
    public static int i(String tag, String msg) { return 0; }
    public static int w(String tag, String msg) { return 0; }
}
""",
    "org/json/JSONException.java": """
package org.json;
public class JSONException extends Exception {}
""",
    "org/json/JSONObject.java": """
package org.json;
public class JSONObject {
    public JSONObject() {}
    public JSONObject put(String name, Object value) throws JSONException { return this; }
    public JSONObject put(String name, int value) throws JSONException { return this; }
    public JSONObject put(String name, boolean value) throws JSONException { return this; }
    public String toString() { return "{}"; }
}
""",
}


def compile_aosp_stubs(javac: str, tmp: str) -> str:
    stub_src = os.path.join(tmp, "stub_src")
    stub_out = os.path.join(tmp, "stub_classes")
    os.makedirs(stub_out, exist_ok=True)
    files = []
    for rel, code in AOSP_STUBS.items():
        path = os.path.join(stub_src, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(code.lstrip())
        files.append(path)
    subprocess.run(
        [javac, "-source", "11", "-target", "11", "-Xlint:-options", "-d", stub_out] + files,
        check=True,
    )
    return stub_out


def build_bridge(out_apk: str):
    out_apk = os.path.abspath(out_apk)
    os.makedirs(os.path.dirname(out_apk), exist_ok=True)

    aapt2 = find_aapt2()
    framework_jar = find_framework_jar()
    javac = find_javac()
    d8 = find_d8()
    desktop_jar = find_desktop_android_jar()

    java_files = sorted(glob.glob(os.path.join(BRIDGE_DIR, "src", "**", "*.java"), recursive=True))
    if not java_files:
        raise RuntimeError("No Java source files found in bridge/src")

    with tempfile.TemporaryDirectory(prefix="hyperos_bridge_") as tmp:
        classes_dir = os.path.join(tmp, "classes")
        dex_dir = os.path.join(tmp, "dex")
        os.makedirs(classes_dir, exist_ok=True)
        os.makedirs(dex_dir, exist_ok=True)

        cp = desktop_jar if desktop_jar else compile_aosp_stubs(javac, tmp)
        print(f"Compiling {len(java_files)} bridge Java file(s) with {javac}...")
        subprocess.run(
            [
                javac,
                "-source",
                "11",
                "-target",
                "11",
                "-Xlint:-options",
                "-cp",
                cp,
                "-d",
                classes_dir,
            ]
            + java_files,
            check=True,
        )

        class_files = sorted(glob.glob(os.path.join(classes_dir, "**", "*.class"), recursive=True))
        if not class_files:
            raise RuntimeError("javac produced no .class files")

        print(f"Dexing {len(class_files)} class file(s) with {d8}...")
        d8_cmd = [d8, "--min-api", "34", "--release", "--output", dex_dir]
        if desktop_jar:
            d8_cmd += ["--lib", desktop_jar]
        d8_cmd += class_files
        d8_env = os.environ.copy()
        javac_dir = os.path.dirname(os.path.abspath(javac))
        d8_env["PATH"] = javac_dir + os.pathsep + d8_env.get("PATH", "")
        subprocess.run(d8_cmd, check=True, env=d8_env)

        classes_dex = os.path.join(dex_dir, "classes.dex")
        if not os.path.isfile(classes_dex):
            raise RuntimeError("d8 did not produce classes.dex")

        res_zip = os.path.join(tmp, "res.zip")
        unaligned = os.path.join(tmp, "unaligned.apk")

        subprocess.run(
            [aapt2, "compile", "--dir", os.path.join(BRIDGE_DIR, "res"), "-o", res_zip],
            check=True,
        )
        subprocess.run(
            [
                aapt2,
                "link",
                "-o",
                unaligned,
                "-I",
                framework_jar,
                "--manifest",
                os.path.join(BRIDGE_DIR, "AndroidManifest.xml"),
                "--min-sdk-version",
                "34",
                "--target-sdk-version",
                "37",
                res_zip,
            ],
            check=True,
        )

        with zipfile.ZipFile(unaligned, "a") as z:
            z.write(classes_dex, "classes.dex", compress_type=zipfile.ZIP_STORED)

        align_and_repack_apk(unaligned, out_apk)
        sign_apk_v2(out_apk)

    print(f"Built & v2-signed Bridge APK -> {out_apk} ({os.path.getsize(out_apk)} bytes)")


def main():
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output_apk_path>", file=sys.stderr)
        sys.exit(1)
    build_bridge(sys.argv[1])


if __name__ == "__main__":
    main()
