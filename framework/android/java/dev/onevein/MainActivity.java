package dev.onevein;

import android.app.Activity;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.os.Bundle;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.widget.EditText;
import org.bloodlang.ui.BloodView;

/** Opens one full-screen view that runs the app. */
public final class MainActivity extends Activity {
    private BloodView view;
    /** Where a finger came down on the text box, until it is clear what the finger does. */
    private MotionEvent down;
    /** The finger moves the page. */
    private boolean pulls;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Live.load(this);
        // The app makes room for the keyboard. Otherwise Android would also move the whole window up.
        getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        view = new BloodView(this);
        view.setId(1); // Must stay the same so Android can restore the view.
        Device.open(this, view);
        // A tapped reminder only counts once, and not again when Android brings the app back.
        boolean again = state != null || (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0;
        if (!again) Device.visit(getIntent());
        setContentView(view);
    }

    /** A finger that moves up or down over the text box moves the page, unless the text itself can scroll. */
    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            pulls = false;
            forget();
            Rect box = new Rect();
            boolean on = getCurrentFocus() instanceof EditText && getCurrentFocus().getGlobalVisibleRect(box);
            if (on && box.contains((int) e.getX(), (int) e.getY()) && e.getToolType(0) == MotionEvent.TOOL_TYPE_FINGER) down = MotionEvent.obtain(e);
        }
        if (pulls) return view.onTouchEvent(e);
        if (down == null || action == MotionEvent.ACTION_DOWN) return super.dispatchTouchEvent(e);
        boolean held = e.getEventTime() - down.getEventTime() >= ViewConfiguration.getLongPressTimeout();
        if (action != MotionEvent.ACTION_MOVE || held || !(getCurrentFocus() instanceof EditText)) {
            forget();
            return super.dispatchTouchEvent(e);
        }
        float x = e.getX() - down.getX(), y = e.getY() - down.getY();
        if (Math.hypot(x, y) <= ViewConfiguration.get(this).getScaledTouchSlop()) return super.dispatchTouchEvent(e);
        pulls = Math.abs(y) > Math.abs(x) && !getCurrentFocus().canScrollVertically(y > 0 ? -1 : 1);
        if (!pulls) {
            forget();
            return super.dispatchTouchEvent(e);
        }
        MotionEvent stop = MotionEvent.obtain(e);
        stop.setAction(MotionEvent.ACTION_CANCEL);
        super.dispatchTouchEvent(stop);
        stop.recycle();
        view.onTouchEvent(down);
        forget();
        return view.onTouchEvent(e);
    }

    private void forget() {
        if (down != null) down.recycle();
        down = null;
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
