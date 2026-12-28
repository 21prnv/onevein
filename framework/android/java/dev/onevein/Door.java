package dev.onevein;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileNotFoundException;

/**
 * Lets the camera app write into one file of this app, for as long as it takes the photo. Other apps can not
 * reach that file, and this one can not be asked for any other.
 */
public final class Door extends ContentProvider {
    static File file(Context context) {
        return new File(context.getCacheDir(), "camera.jpg");
    }

    static Uri address(Context context) {
        return Uri.parse("content://" + context.getPackageName() + ".door/camera.jpg");
    }

    @Override
    public ParcelFileDescriptor openFile(Uri what, String mode) throws FileNotFoundException {
        if (!what.equals(address(getContext()))) throw new FileNotFoundException(what.toString());
        return ParcelFileDescriptor.open(file(getContext()), ParcelFileDescriptor.parseMode(mode));
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public String getType(Uri what) {
        return "image/jpeg";
    }

    @Override
    public Cursor query(Uri what, String[] columns, String where, String[] values, String order) {
        return null;
    }

    @Override
    public Uri insert(Uri what, ContentValues values) {
        return null;
    }

    @Override
    public int update(Uri what, ContentValues values, String where, String[] with) {
        return 0;
    }

    @Override
    public int delete(Uri what, String where, String[] with) {
        return 0;
    }
}
