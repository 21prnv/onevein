package dev.onevein;

import android.app.Activity;
import android.content.res.Configuration;
import android.os.Bundle;
import org.bloodlang.ui.BloodView;

/** Opens one full-screen view that runs the app. */
public final class MainActivity extends Activity {
    static {
        System.loadLibrary("app");
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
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
}
