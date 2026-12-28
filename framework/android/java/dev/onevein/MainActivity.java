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
        Place.decided(this, code);
    }
}
