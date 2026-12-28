package dev.onevein;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.os.FileObserver;
import android.util.Log;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

/**
 * A new version of the app takes the place of this one while {@code onevein run} watches the code. The two
 * leave things for each other in a folder that only a test build looks at.
 */
final class Live {
    private static File folder;
    private static FileObserver observer;
    private static String newer;

    private Live() {}

    /** Loads the app's code: the newest version from the folder, or else the one it was installed with. */
    @SuppressLint("UnsafeDynamicallyLoadedCode")
    static void load(Activity activity) {
        if ((activity.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
            System.loadLibrary("app");
            return;
        }
        folder = new File(activity.getFilesDir(), "live");
        folder.mkdirs();
        String now = read("current");
        File code = new File(folder, now == null ? "none" : now);
        if (code.exists()) System.load(code.getPath());
        else System.loadLibrary("app");
    }

    /** Hears about new versions from now on, and about one that came just before. The app is listening. */
    private static void watch() {
        if (folder == null || observer != null) return;
        observer = new FileObserver(folder, FileObserver.MOVED_TO) {
            @Override
            public void onEvent(int event, String name) {
                if ("leave".equals(name)) hear();
            }
        };
        observer.startWatching();
        hear();
    }

    private static synchronized void hear() {
        String name = read("leave");
        if (name == null) return;
        newer = name;
        new File(folder, "leave").delete();
        Device.tell("leave");
    }

    /** Leaves the state of the app, and starts the new version. Android has no way to unload the old one. */
    static void leave(Activity activity, byte[] state) {
        if (folder == null || newer == null) return;
        if (!write("state", Device.pack("state", state)) || !write("current", newer.getBytes(StandardCharsets.UTF_8))) return;
        activity.startActivity(Intent.makeRestartActivityTask(activity.getComponentName()));
        activity.overridePendingTransition(0, 0);
        Runtime.getRuntime().exit(0);
    }

    /** What the last version left, if there is any. The app asks for it when it opens. */
    static byte[] state() {
        watch();
        File file = new File(folder == null ? new File("/none") : folder, "state");
        try {
            byte[] all = file.exists() ? Files.readAllBytes(file.toPath()) : new byte[0];
            file.delete();
            return all;
        } catch (IOException e) {
            return new byte[0];
        }
    }

    /** A file of the app's {@code assets} folder that changed since the app was installed, or null. */
    static File asset(String name) {
        File file = folder == null ? null : new File(folder, "assets/" + name);
        return file != null && file.exists() ? file : null;
    }

    private static boolean write(String name, byte[] bytes) {
        try {
            Files.write(new File(folder, name).toPath(), bytes);
            return true;
        } catch (IOException e) {
            Log.w("OneVein", "The new version could not start", e);
            return false;
        }
    }

    private static String read(String name) {
        try {
            return new String(Files.readAllBytes(new File(folder, name).toPath()), StandardCharsets.UTF_8).trim();
        } catch (IOException e) {
            return null;
        }
    }
}
