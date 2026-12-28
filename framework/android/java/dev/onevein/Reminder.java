package dev.onevein;

import android.app.Activity;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.util.Log;
import java.time.LocalTime;
import java.time.ZonedDateTime;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Notifications that the app plans itself. The phone wakes this up when one is due, also while the app is
 * closed. It forgets them when it restarts, so the app keeps a list and plans them again.
 */
public final class Reminder extends BroadcastReceiver {
    private static final String CHANNEL = "reminders";
    /** The extra of an intent with the page to open. */
    static final String PAGE = "page";
    /** Only phones since Android 13 ask the user. */
    private static final String MAY = "android.permission.POST_NOTIFICATIONS";

    /** The reminders that wait for the user to decide, by the number of the question. */
    private static final Map<Integer, Runnable> undecided = new HashMap<>();

    /** Plans one. {@code when} is a minute of every day or, if it is not {@code daily}, milliseconds from now. */
    static void plan(Activity activity, int n, String key, String title, String text, String page, boolean daily, long when) {
        JSONObject what = new JSONObject();
        try {
            what.put("title", title).put("text", text).put(PAGE, page).put("daily", daily).put("when", daily ? when : System.currentTimeMillis() + when);
        } catch (JSONException e) {
            throw new IllegalArgumentException(e);
        }
        Runnable go = () -> {
            boolean may = activity.getSystemService(NotificationManager.class).areNotificationsEnabled();
            if (may) {
                list(activity).edit().putString(key, what.toString()).apply();
                arm(activity, key, what);
            }
            Device.tell("answer", String.valueOf(n), may ? "200" : "0", may ? "" : "no notes", "");
        };
        if (Build.VERSION.SDK_INT < 33 || activity.checkSelfPermission(MAY) == PackageManager.PERMISSION_GRANTED) {
            go.run();
        } else if (!Place.named(activity).contains(MAY)) {
            Log.w("OneVein", "platforms/android/AndroidManifest.xml needs <uses-permission> for " + MAY);
            go.run();
        } else {
            undecided.put(n, go);
            activity.requestPermissions(new String[] {MAY}, n * 4 + 2);
        }
    }

    static void decided(int code) {
        Runnable go = undecided.remove(code / 4);
        if (go != null) go.run();
    }

    /** Takes one back, also if it shows already. */
    static void drop(Context context, String key) {
        context.getSystemService(AlarmManager.class).cancel(alarm(context, key));
        context.getSystemService(NotificationManager.class).cancel(key, 0);
        list(context).edit().remove(key).apply();
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent.getData() == null) {
            // The phone started, or its clock changed. One that is late shows now.
            for (String key : list(context).getAll().keySet()) arm(context, key, find(context, key));
            return;
        }
        String key = intent.getData().getSchemeSpecificPart();
        JSONObject what = find(context, key);
        if (what == null) return;
        show(context, key, what);
        if (what.optBoolean("daily")) arm(context, key, what);
        else list(context).edit().remove(key).apply();
    }

    private static SharedPreferences list(Context context) {
        return context.getSharedPreferences("onevein.reminders", Context.MODE_PRIVATE);
    }

    private static JSONObject find(Context context, String key) {
        try {
            String what = list(context).getString(key, null);
            return what == null ? null : new JSONObject(what);
        } catch (JSONException e) {
            return null;
        }
    }

    private static Uri name(String key) {
        return Uri.fromParts("reminder", key, null);
    }

    private static PendingIntent alarm(Context context, String key) {
        Intent wake = new Intent(context, Reminder.class).setData(name(key));
        return PendingIntent.getBroadcast(context, 0, wake, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static void arm(Context context, String key, JSONObject what) {
        if (what == null) return;
        long when = what.optLong("when");
        if (what.optBoolean("daily")) {
            ZonedDateTime now = ZonedDateTime.now();
            ZonedDateTime next = now.with(LocalTime.of((int) when / 60, (int) when % 60));
            when = (next.isAfter(now) ? next : next.plusDays(1)).toInstant().toEpochMilli();
        }
        // To the minute would take a permission that Google only gives to clocks and calendars.
        context.getSystemService(AlarmManager.class).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, when, alarm(context, key));
    }

    private static void show(Context context, String key, JSONObject what) {
        NotificationManager notes = context.getSystemService(NotificationManager.class);
        String own = context.getPackageName();
        String title = context.getString(context.getResources().getIdentifier("onevein_reminders", "string", own));
        notes.createNotificationChannel(new NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_HIGH));
        Intent open = new Intent(context, MainActivity.class).setData(name(key)).putExtra(PAGE, what.optString(PAGE))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        String text = what.optString("text");
        notes.notify(key, 0, new Notification.Builder(context, CHANNEL)
            .setSmallIcon(context.getResources().getIdentifier("onevein_note", "drawable", own))
            .setContentTitle(what.optString("title"))
            .setContentText(text)
            .setStyle(new Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
            .build());
    }
}
