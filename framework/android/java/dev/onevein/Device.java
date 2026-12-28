package dev.onevein;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.os.Build;
import android.view.WindowInsetsController;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import org.bloodlang.ui.BloodView;

/**
 * What the app gets from the phone, and what it asks of the phone. A message is a name with some parts:
 * how many parts, then the length and the bytes of each, as in framework/vein/wire.blood.
 */
final class Device {
    private static Activity activity;
    private static BloodView view;

    private Device() {}

    static void open(Activity in, BloodView on) {
        activity = in;
        view = on;
    }

    /** What the app should know before it draws. The app calls it on its own thread. */
    static byte[] first() {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        add(out, pack("look", look(activity.getResources().getConfiguration())));
        for (Map.Entry<String, ?> kept : store().getAll().entrySet()) {
            String value = (String) kept.getValue();
            add(out, pack("kept", kept.getKey(), value.substring(1, value.length() - 1)));
        }
        return out.toByteArray();
    }

    /**
     * What Env.save keeps. Every value has a quote at both ends, because Android adds spaces to one that
     * ends in a new line.
     */
    private static SharedPreferences store() {
        return activity.getSharedPreferences("onevein", Context.MODE_PRIVATE);
    }

    static void changed(Configuration now) {
        tell("look", look(now));
    }

    private static String look(Configuration now) {
        boolean dark = (now.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        return dark ? "dark" : "light";
    }

    /** Does what the app asked for. The app calls it on its own thread. */
    static void call(byte[] messages) {
        ByteBuffer in = ByteBuffer.wrap(messages).order(ByteOrder.LITTLE_ENDIAN);
        while (in.remaining() >= 4) {
            List<byte[]> parts = new ArrayList<>();
            for (int left = in.getInt(); left > 0; left--) {
                byte[] part = new byte[in.getInt()];
                in.get(part);
                parts.add(part);
            }
            activity.runOnUiThread(() -> handle(parts));
        }
    }

    private static void handle(List<byte[]> parts) {
        switch (text(parts, 0)) {
            case "look": show(text(parts, 1).equals("light")); break;
            case "keep": store().edit().putString(text(parts, 1), '"' + text(parts, 2) + '"').apply(); break;
            case "forget": store().edit().remove(text(parts, 1)).apply(); break;
            default: break;
        }
    }

    /** Dark icons in the bars of the phone when the app is light. */
    private static void show(boolean light) {
        view.setDarkStatusBarIcons(light);
        WindowInsetsController bars = Build.VERSION.SDK_INT >= 30 ? activity.getWindow().getInsetsController() : null;
        int mask = Build.VERSION.SDK_INT >= 30 ? WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS : 0;
        if (bars != null) bars.setSystemBarsAppearance(light ? mask : 0, mask);
    }

    /** Sends a message to the app. Any thread may call it. */
    private static void tell(Object... parts) {
        if (view != null) view.postEvent(0, pack(parts));
    }

    private static String text(List<byte[]> parts, int i) {
        return i < parts.size() ? new String(parts.get(i), StandardCharsets.UTF_8) : "";
    }

    /** Packs strings and bytes into one message. */
    private static byte[] pack(Object... parts) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        put(out, parts.length);
        for (Object part : parts) {
            byte[] bytes = part instanceof byte[] ? (byte[]) part : ((String) part).getBytes(StandardCharsets.UTF_8);
            put(out, bytes.length);
            add(out, bytes);
        }
        return out.toByteArray();
    }

    private static void add(ByteArrayOutputStream out, byte[] bytes) {
        out.write(bytes, 0, bytes.length);
    }

    private static void put(ByteArrayOutputStream out, int n) {
        for (int shift = 0; shift < 32; shift += 8) out.write(n >> shift);
    }
}
