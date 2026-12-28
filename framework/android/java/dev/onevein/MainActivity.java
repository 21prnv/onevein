package dev.onevein;

import android.app.Activity;
import android.content.Intent;
import android.content.res.Configuration;
import android.os.Bundle;
import org.bloodlang.ui.BloodView;

/** Opens one full-screen view that runs the app. */
public final class MainActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Live.load(this);
        BloodView view = new BloodView(this);
        view.setId(1); // Must stay the same so Android can restore the view.
        Device.open(this, view);
        // A tapped reminder only counts once, and not again when Android brings the app back.
        boolean again = state != null || (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0;
        if (!again) Device.visit(getIntent());
        setContentView(view);
    }

    @Override
    public void onConfigurationChanged(Configuration now) {
        super.onConfigurationChanged(now);
        Device.changed(now);
    }

    @Override
    protected void onActivityResult(int code, int result, Intent data) {
        super.onActivityResult(code, result, data);
        Photo.back(this, code, result, data);
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] what, int[] answers) {
        super.onRequestPermissionsResult(code, what, answers);
        if (code % 4 == 2) Reminder.decided(code);
        else Place.decided(this, code);
    }

    /** The user tapped a reminder while the app was open, or while Android kept its window without the app. */
    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        Device.visit(intent);
    }
}
