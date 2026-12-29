package dev.onevein;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.ImageDecoder;
import android.net.ConnectivityManager;
import android.net.Uri;
import android.net.http.HttpResponseCache;
import android.os.Build;
import android.text.Layout;
import android.util.Log;
import android.view.HapticFeedbackConstants;
import android.view.View;
import android.view.WindowInsetsController;
import android.widget.EditText;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.bloodlang.ui.BloodView;

/**
 * What the app gets from the phone, and what it asks of the phone. A message is a name with some parts:
 * how many parts, then the length and the bytes of each, as in framework/vein/wire.blood.
 */
final class Device {
    private static Activity activity;
    private static BloodView view;

    private Device() {}

    /** The page of a tapped reminder, for an app that does not run yet, or null. */
    private static String link;
    private static boolean runs;

    static void open(Activity in, BloodView on) {
        activity = in;
        view = on;
        runs = false;
        link = null;
    }

    /** What the app should know before it draws. The app calls it on its own thread. */
    static byte[] first() {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        add(out, pack("look", look(activity.getResources().getConfiguration())));
        for (Map.Entry<String, ?> kept : store().getAll().entrySet()) {
            String value = (String) kept.getValue();
            add(out, pack("kept", kept.getKey(), value.substring(1, value.length() - 1)));
        }
        synchronized (Device.class) {
            runs = true;
            if (link != null) add(out, pack("visit", link));
        }
        add(out, Live.state());
        return out.toByteArray();
    }

    /**
     * What Env.save keeps. Every value has a quote at both ends, because Android adds spaces to one that
     * ends in a new line.
     */
    private static SharedPreferences store() {
        return activity.getSharedPreferences("onevein", Context.MODE_PRIVATE);
    }

    /** Opens the page of the reminder that was tapped, if {@code intent} is from one. */
    static synchronized void visit(Intent intent) {
        String page = intent.getStringExtra(Reminder.PAGE);
        if (page == null || page.isEmpty()) return;
        if (runs) tell("visit", page);
        else link = page;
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
            case "ask": ask(parts); break;
            case "stop": stop(text(parts, 1)); break;
            case "picture": picture(parts); break;
            case "launch": start(new Intent(Intent.ACTION_VIEW, Uri.parse(text(parts, 1)))); break;
            case "share": share(text(parts, 1)); break;
            case "copy": activity.getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("", text(parts, 1))); break;
            case "buzz": buzz(text(parts, 1)); break;
            case "photo": Photo.ask(activity, Integer.parseInt(text(parts, 1)), text(parts, 2).equals("camera")); break;
            case "remind":
                Reminder.plan(activity, Integer.parseInt(text(parts, 1)), text(parts, 2), text(parts, 3), text(parts, 4), text(parts, 5), text(parts, 6).equals("daily"), Long.parseLong(text(parts, 7)));
                break;
            case "unremind": Reminder.drop(activity, text(parts, 1)); break;
            case "locate": Place.ask(activity, Integer.parseInt(text(parts, 1)), text(parts, 2).equals("spot")); break;
            case "discard": discard(text(parts, 1)); break;
            case "state": Live.leave(activity, parts.get(1)); break;
            case "pen": pen(text(parts, 1), text(parts, 2), text(parts, 3), text(parts, 4), 60); break;
            case "note": Log.i("OneVein", text(parts, 1)); break;
            case "unwanted": wanted.remove(text(parts, 1)); break;
            default: break;
        }
    }

    /** Opens another app. A phone may have none that can do it. */
    private static void start(Intent intent) {
        try {
            activity.startActivity(intent);
        } catch (ActivityNotFoundException e) {
            Log.w("OneVein", "No app can open " + intent.getData(), e);
        }
    }

    /** Offers the user the apps that can send this text or link. */
    private static void share(String what) {
        Intent send = new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, what);
        start(Intent.createChooser(send, null));
    }

    private static void discard(String photo) {
        File file = Photo.file(activity, photo);
        if (file != null) file.delete();
    }

    /** {@code feel} is a name of {@code vein.Feel}. */
    private static void buzz(String feel) {
        boolean named = Build.VERSION.SDK_INT >= 30;
        switch (feel) {
            case "Tap": view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY); break;
            case "Done": view.performHapticFeedback(named ? HapticFeedbackConstants.CONFIRM : HapticFeedbackConstants.CONTEXT_CLICK); break;
            default: view.performHapticFeedback(named ? HapticFeedbackConstants.REJECT : HapticFeedbackConstants.LONG_PRESS); break;
        }
    }

    /** How long a server may stay silent, in milliseconds. The other platforms use the same time. */
    private static final int PATIENCE = 30_000;

    /** The requests that still run, by their number. */
    private static final Map<String, HttpURLConnection> asked = new ConcurrentHashMap<>();
    private static final ExecutorService workers = Executors.newCachedThreadPool();

    /**
     * Sends a request. Its parts are its number, method, address and body, the name of a photo to send in place
     * of the body, then names and values of headers.
     */
    private static void ask(List<byte[]> parts) {
        String n = text(parts, 1);
        String url = text(parts, 3);
        HttpURLConnection line;
        try {
            line = (HttpURLConnection) new URL(url).openConnection();
            line.setRequestMethod(text(parts, 2));
        } catch (IOException | ClassCastException e) {
            Log.w("OneVein", url + " is not a web address", e);
            tell("answer", n, "0", "", "");
            return;
        }
        line.setConnectTimeout(PATIENCE);
        line.setReadTimeout(PATIENCE);
        line.setUseCaches(false);
        for (int i = 6; i + 1 < parts.size(); i += 2) line.setRequestProperty(text(parts, i), text(parts, i + 1));
        asked.put(n, line);
        workers.execute(() -> {
            byte[] answer;
            try {
                File photo = Photo.file(activity, text(parts, 5));
                byte[] body = photo == null ? parts.get(4) : Files.readAllBytes(photo.toPath());
                if (body.length > 0 && !text(parts, 2).equals("GET")) {
                    line.setDoOutput(true);
                    line.setFixedLengthStreamingMode(body.length);
                    line.getOutputStream().write(body);
                }
                int status = line.getResponseCode();
                InputStream in = status < 400 ? line.getInputStream() : line.getErrorStream();
                answer = pack("answer", n, String.valueOf(status), "", in == null ? new byte[0] : all(in));
            } catch (NoSuchFileException e) {
                answer = pack("answer", n, "0", "no photo", "");
            } catch (IOException | RuntimeException e) {
                if (asked.containsKey(n)) Log.w("OneVein", "No answer from " + line.getURL().getHost(), e);
                answer = pack("answer", n, "0", e instanceof SocketTimeoutException ? "slow" : online() ? "" : "offline", "");
            }
            line.disconnect();
            if (asked.remove(n) != null) send(answer);
        });
    }

    private static void stop(String n) {
        HttpURLConnection line = asked.remove(n);
        if (line != null) workers.execute(line::disconnect);
    }

    /** Blood's renderer has 16 MB for pictures, so on a very sharp screen they get two pixels per point. */
    private static final float SHARPEST = 2;

    /** The numbers of the pictures the app still waits for. */
    private static final Set<String> wanted = ConcurrentHashMap.newKeySet();
    private static final ExecutorService painters = Executors.newFixedThreadPool(6);

    /**
     * Loads a picture for the app. Its parts are its number, where it comes from, its size in points and how
     * it fits.
     */
    private static void picture(List<byte[]> parts) {
        String n = text(parts, 1);
        String from = text(parts, 2);
        float scale = Math.min(activity.getResources().getDisplayMetrics().density, SHARPEST);
        int w = (int) Math.ceil(Integer.parseInt(text(parts, 3)) * scale);
        int h = (int) Math.ceil(Integer.parseInt(text(parts, 4)) * scale);
        boolean inside = text(parts, 5).equals("inside");
        wanted.add(n);
        painters.execute(() -> {
            // It may have left the screen while it waited for its turn.
            if (!wanted.contains(n)) return;
            byte[] answer;
            try {
                Bitmap cut = cut(from.matches("https?://.*") ? download(from) : own(from), w, h, inside);
                answer = pack("picture", n, String.valueOf(cut.getWidth()), String.valueOf(cut.getHeight()), pixels(cut));
                cut.recycle();
            } catch (IOException | RuntimeException e) {
                Log.w("OneVein", "No picture from " + from, e);
                answer = pack("picture", n, "0", "0", "");
            }
            if (wanted.remove(n)) send(answer);
        });
    }

    /** A photo the app keeps, or a file from its assets folder. */
    private static byte[] own(String name) throws IOException {
        File photo = Photo.file(activity, name);
        if (photo != null) return Files.readAllBytes(photo.toPath());
        File changed = Live.asset(name);
        return changed != null ? Files.readAllBytes(changed.toPath()) : all(activity.getAssets().open(name));
    }

    /** Pictures stay on the phone for as long as the server says, up to 200 MB. */
    private static byte[] download(String url) throws IOException {
        synchronized (wanted) {
            if (HttpResponseCache.getInstalled() == null) HttpResponseCache.install(new File(activity.getCacheDir(), "pictures"), 200L << 20);
        }
        HttpURLConnection line = (HttpURLConnection) new URL(url).openConnection();
        line.setConnectTimeout(PATIENCE);
        line.setReadTimeout(PATIENCE);
        int status = line.getResponseCode();
        if (status < 200 || status > 299) throw new IOException("The server answered " + status);
        return all(line.getInputStream());
    }

    /** Decodes a picture and fits it in w x h pixels, or cuts it to them. A smaller picture keeps its size. */
    private static Bitmap cut(byte[] file, int w, int h, boolean inside) throws IOException {
        float[] stretch = {1};
        Bitmap small = ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(file)), (decoder, about, source) -> {
            int wide = about.getSize().getWidth();
            int high = about.getSize().getHeight();
            float k = inside ? Math.min((float) w / wide, (float) h / high) : Math.max((float) w / wide, (float) h / high);
            // The renderer stretches a picture that is too small.
            stretch[0] = Math.max(1, k);
            decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
            if (k < 1) decoder.setTargetSize(Math.max(1, Math.round(wide * k)), Math.max(1, Math.round(high * k)));
        });
        int wide = Math.max(1, Math.round(w / stretch[0]));
        int high = Math.max(1, Math.round(h / stretch[0]));
        Bitmap out = Bitmap.createBitmap(wide, high, Bitmap.Config.ARGB_8888);
        out.setHasAlpha(inside || small.hasAlpha());
        new Canvas(out).drawBitmap(small, (wide - small.getWidth()) / 2f, (high - small.getHeight()) / 2f, null);
        small.recycle();
        return out;
    }

    /** Red, green, blue and alpha of every pixel. The colours are not dimmed by their alpha. */
    private static byte[] pixels(Bitmap from) {
        byte[] out = new byte[from.getWidth() * from.getHeight() * 4];
        if (!from.hasAlpha()) {
            from.copyPixelsToBuffer(ByteBuffer.wrap(out));
            return out;
        }
        int[] all = new int[from.getWidth() * from.getHeight()];
        from.getPixels(all, 0, from.getWidth(), 0, 0, from.getWidth(), from.getHeight());
        for (int i = 0, at = 0; i < all.length; i++) {
            out[at++] = (byte) (all[i] >> 16);
            out[at++] = (byte) (all[i] >> 8);
            out[at++] = (byte) all[i];
            out[at++] = (byte) (all[i] >> 24);
        }
        return out;
    }

    private static boolean online() {
        return activity.getSystemService(ConnectivityManager.class).getActiveNetwork() != null;
    }

    private static byte[] all(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] some = new byte[16384];
        for (int n = in.read(some); n >= 0; n = in.read(some)) out.write(some, 0, n);
        in.close();
        return out.toByteArray();
    }

    /** Dark icons in the bars of the phone when the app is light. */
    private static void show(boolean light) {
        view.setDarkStatusBarIcons(light);
        WindowInsetsController bars = Build.VERSION.SDK_INT >= 30 ? activity.getWindow().getInsetsController() : null;
        int mask = Build.VERSION.SDK_INT >= 30 ? WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS : 0;
        if (bars != null) bars.setSystemBarsAppearance(light ? mask : 0, mask);
    }

    /**
     * Tells the app how tall the text is in the text box people type in, and where the line with the caret is.
     * Before that, the caret goes to the place `x`, `y` in the text, if there is one. The text is `size` bytes long.
     */
    private static void pen(String field, String x, String y, String size, int tries) {
        view.post(() -> {
            View focus = activity.getCurrentFocus();
            EditText box = focus instanceof EditText ? (EditText) focus : null;
            Layout lines = box == null ? null : box.getLayout();
            // A new box gets its text, the focus and a size one after the other in the frames that are on their way.
            boolean ready = lines != null
                && (x.isEmpty() || Integer.toString(box.getText().toString().getBytes(StandardCharsets.UTF_8).length).equals(size));
            if (!ready) {
                if (tries > 0) view.postOnAnimation(() -> pen(field, x, y, size, tries - 1));
                return;
            }
            float point = activity.getResources().getDisplayMetrics().density;
            if (!x.isEmpty()) box.setSelection(box.getOffsetForPosition(Float.parseFloat(x) * point, Float.parseFloat(y) * point));
            int line = lines.getLineForOffset(Math.max(0, box.getSelectionEnd()));
            int top = lines.getLineTop(line) - box.getScrollY(), bottom = lines.getLineBottom(line) - box.getScrollY();
            tell("pen", field, sixteenths(lines.getHeight() / point), sixteenths(top / point), sixteenths(bottom / point));
        });
    }

    private static String sixteenths(float points) {
        return Integer.toString(Math.max(0, Math.round(points * 16)));
    }

    /** Sends a message to the app. Any thread may call it. */
    static void tell(Object... parts) {
        send(pack(parts));
    }

    private static void send(byte[] message) {
        if (view != null) view.postEvent(0, message);
    }

    private static String text(List<byte[]> parts, int i) {
        return i < parts.size() ? new String(parts.get(i), StandardCharsets.UTF_8) : "";
    }

    /** Packs strings and bytes into one message. */
    static byte[] pack(Object... parts) {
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
