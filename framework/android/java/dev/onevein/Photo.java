package dev.onevein;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ImageDecoder;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.util.Log;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.UUID;

/**
 * Photos the user takes or picks. The app keeps each one as an upright JPEG in a folder of its own. Coding it
 * again also drops where it was taken, which people do not expect to send along.
 */
final class Photo {
    /** The longest side a photo keeps, in pixels. The other platforms use the same. */
    private static final int LARGEST = 4096;

    /** What the names of photos start with, as in framework/vein/photo.blood. */
    private static final String PHOTO = "photo:";

    private Photo() {}

    /** Where a photo with this name is, or null if it can not be the name of one. */
    static File file(Context context, String name) {
        String file = name.startsWith(PHOTO) ? name.substring(PHOTO.length()) : "";
        if (file.isEmpty() || file.startsWith(".") || file.contains("/")) return null;
        return new File(new File(context.getFilesDir(), "photos"), file);
    }

    /** Opens the camera or the library. The answer comes in {@link #back}, with twice {@code n}, or one more for the camera. */
    static void ask(Activity activity, int n, boolean camera) {
        Intent open;
        if (camera) {
            Door.file(activity).delete();
            open = new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, Door.address(activity))
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } else if (Build.VERSION.SDK_INT >= 33) {
            open = new Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*");
        } else {
            open = new Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE);
        }
        try {
            activity.startActivityForResult(open, n * 2 + (camera ? 1 : 0));
        } catch (ActivityNotFoundException e) {
            answer(n, null, camera ? "no camera" : "no photo");
        } catch (SecurityException e) {
            // Only an app that names the CAMERA permission in its manifest has to ask for it.
            answer(n, null, "denied");
        }
    }

    static void back(Activity activity, int code, int result, Intent data) {
        int n = code / 2;
        Uri from = code % 2 == 1 ? Uri.fromFile(Door.file(activity)) : data == null ? null : data.getData();
        if (result != Activity.RESULT_OK || from == null) {
            answer(n, null, "cancelled");
            return;
        }
        new Thread(() -> {
            String name = null;
            try {
                name = keep(activity, from);
            } catch (IOException | RuntimeException e) {
                Log.w("OneVein", "That photo could not be read", e);
            }
            Door.file(activity).delete();
            answer(n, name, "no photo");
        }).start();
    }

    private static void answer(int n, String name, String why) {
        Device.tell("picked", String.valueOf(n), name == null ? "0" : "200", name == null ? why : "", name == null ? "" : name);
    }

    private static String keep(Context context, Uri from) throws IOException {
        Bitmap photo = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.getContentResolver(), from), (decoder, about, source) -> {
            int wide = about.getSize().getWidth();
            int high = about.getSize().getHeight();
            float k = (float) LARGEST / Math.max(wide, high);
            decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
            if (k < 1) decoder.setTargetSize(Math.max(1, Math.round(wide * k)), Math.max(1, Math.round(high * k)));
        });
        if (photo.hasAlpha()) {
            // A JPEG can not be see-through.
            Bitmap flat = Bitmap.createBitmap(photo.getWidth(), photo.getHeight(), Bitmap.Config.ARGB_8888);
            flat.eraseColor(Color.WHITE);
            new Canvas(flat).drawBitmap(photo, 0, 0, null);
            photo = flat;
        }
        String name = PHOTO + UUID.randomUUID() + ".jpg";
        File file = file(context, name);
        file.getParentFile().mkdirs();
        try (OutputStream out = new FileOutputStream(file)) {
            photo.compress(Bitmap.CompressFormat.JPEG, 90, out);
        }
        return name;
    }
}
