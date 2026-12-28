package dev.onevein;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.location.LocationRequest;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** Where the phone is. It is asked once for every question of the app. */
final class Place {
    /** How long the phone may look, in milliseconds. The other platforms use about the same time. */
    private static final int PATIENCE = 30_000;

    private static final String ROUGH = Manifest.permission.ACCESS_COARSE_LOCATION;
    private static final String EXACT = Manifest.permission.ACCESS_FINE_LOCATION;

    private Place() {}

    /** Asks the user first, if they did not decide yet. {@link #decided} then goes on. */
    static void ask(Activity activity, int n, boolean exact) {
        // Android wants both permissions for an exact place, so that the user can choose.
        List<String> want = exact ? Arrays.asList(ROUGH, EXACT) : Arrays.asList(ROUGH);
        List<String> named = named(activity);
        if (!named.containsAll(want)) {
            Log.w("OneVein", "platforms/android/AndroidManifest.xml needs <uses-permission> for " + want);
            answer(n, null, "no place");
            return;
        }
        boolean may = allowed(activity, ROUGH) && (!exact || allowed(activity, EXACT));
        if (may) find(activity, n, exact);
        else activity.requestPermissions(want.toArray(new String[0]), n * 2 + (exact ? 1 : 0));
    }

    static void decided(Activity activity, int code) {
        // A user who only allows a rough place gives the app that.
        if (allowed(activity, ROUGH)) find(activity, code / 2, code % 2 == 1 && allowed(activity, EXACT));
        else answer(code / 2, null, "not allowed");
    }

    private static boolean allowed(Activity activity, String what) {
        return activity.checkSelfPermission(what) == PackageManager.PERMISSION_GRANTED;
    }

    /** The permissions in the manifest of the app. */
    private static List<String> named(Activity activity) {
        try {
            PackageInfo about = activity.getPackageManager().getPackageInfo(activity.getPackageName(), PackageManager.GET_PERMISSIONS);
            return about.requestedPermissions == null ? new ArrayList<>() : Arrays.asList(about.requestedPermissions);
        } catch (PackageManager.NameNotFoundException e) {
            return new ArrayList<>();
        }
    }

    private static void find(Activity activity, int n, boolean exact) {
        LocationManager places = activity.getSystemService(LocationManager.class);
        if (!places.isLocationEnabled()) {
            answer(n, null, "off");
            return;
        }
        String by = source(places, exact);
        try {
            if (by == null) {
                answer(n, null, "no place");
            } else if (Build.VERSION.SDK_INT >= 31) {
                LocationRequest how = new LocationRequest.Builder(0).setQuality(LocationRequest.QUALITY_HIGH_ACCURACY).setDurationMillis(PATIENCE).build();
                places.getCurrentLocation(by, how, null, activity.getMainExecutor(), at -> answer(n, at, "no place"));
            } else if (Build.VERSION.SDK_INT >= 30) {
                places.getCurrentLocation(by, null, activity.getMainExecutor(), at -> answer(n, at, "no place"));
            } else {
                once(places, by, n);
            }
        } catch (SecurityException e) {
            answer(n, null, "not allowed");
        }
    }

    /**
     * What finds the place. Networks nearby are quick, and enough for a rough one. A phone that may not look at
     * those has satellites. Since Android 12 there is one that joins them all, but for a rough place it never
     * turns the satellites on.
     */
    private static String source(LocationManager places, boolean exact) {
        List<String> by = new ArrayList<>();
        if (exact && Build.VERSION.SDK_INT >= 31) by.add(LocationManager.FUSED_PROVIDER);
        by.add(exact ? LocationManager.GPS_PROVIDER : LocationManager.NETWORK_PROVIDER);
        if (exact) by.add(LocationManager.NETWORK_PROVIDER);
        // Before Android 12, only apps that may know the exact place could use the satellites.
        else if (Build.VERSION.SDK_INT >= 31) by.add(LocationManager.GPS_PROVIDER);
        for (String name : by) if (places.getAllProviders().contains(name) && places.isProviderEnabled(name)) return name;
        return null;
    }

    /** For phones older than Android 11, which look until someone stops them. */
    @SuppressWarnings("deprecation")
    private static void once(LocationManager places, String by, int n) {
        Handler clock = new Handler(Looper.getMainLooper());
        LocationListener listener = new LocationListener() {
            @Override
            public void onLocationChanged(Location at) {
                clock.removeCallbacksAndMessages(null);
                answer(n, at, "no place");
            }

            @Override
            public void onStatusChanged(String name, int status, Bundle more) {}

            @Override
            public void onProviderEnabled(String name) {}

            @Override
            public void onProviderDisabled(String name) {}
        };
        places.requestSingleUpdate(by, listener, Looper.getMainLooper());
        clock.postDelayed(() -> {
            places.removeUpdates(listener);
            answer(n, null, "no place");
        }, PATIENCE);
    }

    private static void answer(int n, Location at, String why) {
        String place = at == null ? "" : String.format(Locale.ROOT, "{\"lat\":%.7f,\"lon\":%.7f,\"within\":%.0f}", at.getLatitude(), at.getLongitude(), at.getAccuracy());
        Device.tell("answer", String.valueOf(n), at == null ? "0" : "200", at == null ? why : "", place);
    }
}
