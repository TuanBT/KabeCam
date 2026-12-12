package io.github.kabecam;

import android.app.Activity;
import android.content.res.Configuration;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Bốn màn hình: đăng nhập, lưới camera, một camera HD, xem lại.
 * Remote: OK để phóng to hoặc thu nhỏ, Quay lại để về màn trước.
 * Dùng được cả trên TV (nằm ngang) lẫn điện thoại (dọc hoặc ngang).
 */
public class MainActivity extends Activity {
    private enum Screen { LOGIN, GRID, SINGLE, PLAYBACK }

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<CameraCell> cells = new ArrayList<>();
    private Account account;
    private String host;
    private Screen screen = Screen.LOGIN;
    private int attempt; // để bỏ qua kết quả của lần đăng nhập cũ
    private int selected = 1;
    private PlaybackScreen playback;
    /** Trên TV, thanh "KabeCam / Xem lại" nằm đè lên hình và tự mờ đi. */
    private AutoHide barHider;
    private Button barButton;

    private EditText serialField;
    private EditText userField;
    private EditText passwordField;
    private EditText camerasField;
    private Button loginButton;
    private TextView status;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        account = Account.load(this);
        showSystemBars();
        showLogin();
        if (account.isComplete()) signIn(); // đã có tài khoản thì vào thẳng
    }

    private void showLogin() {
        closeCameras();
        screen = Screen.LOGIN;
        attempt++;

        LinearLayout form = new LinearLayout(this);
        form.setOrientation(LinearLayout.VERTICAL);
        form.setGravity(Gravity.CENTER);
        int pad = dp(24);
        form.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("KabeCam");
        title.setTextSize(30);
        title.setTextColor(Color.WHITE);
        form.addView(title, new LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));

        serialField = field(form, "Số SN (in trên tem của đầu ghi)", account.serial,
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        userField = field(form, "Tên đăng nhập", account.user,
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        passwordField = field(form, "Mật khẩu", account.password,
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        camerasField = field(form, "Số camera", String.valueOf(account.cameras), InputType.TYPE_CLASS_NUMBER);

        loginButton = new Button(this);
        loginButton.setText("Đăng nhập");
        loginButton.setOnClickListener(v -> signIn());
        form.addView(loginButton, new LinearLayout.LayoutParams(formWidth(), LayoutParams.WRAP_CONTENT));

        status = new TextView(this);
        status.setTextSize(16);
        status.setGravity(Gravity.CENTER);
        form.addView(status, new LinearLayout.LayoutParams(formWidth(), LayoutParams.WRAP_CONTENT));

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.addView(form);
        setContentView(scroll);
        loginButton.requestFocus();
    }

    private EditText field(LinearLayout form, String label, String value, int type) {
        TextView name = new TextView(this);
        name.setText(label);
        form.addView(name, new LinearLayout.LayoutParams(formWidth(), LayoutParams.WRAP_CONTENT));
        EditText edit = new EditText(this);
        // setSingleLine phải đứng trước: gọi sau sẽ làm mật khẩu hiện chữ rõ.
        edit.setSingleLine(true);
        edit.setInputType(type);
        edit.setImeOptions(EditorInfo.IME_ACTION_NEXT | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        edit.setText(value);
        form.addView(edit, new LinearLayout.LayoutParams(formWidth(), LayoutParams.WRAP_CONTENT));
        return edit;
    }

    /** 360dp, hoặc hẹp hơn nếu điện thoại cầm dọc không đủ chỗ. */
    private int formWidth() {
        DisplayMetrics screen = getResources().getDisplayMetrics();
        return Math.min(dp(360), Math.min(screen.widthPixels, screen.heightPixels) - dp(48));
    }

    private void signIn() {
        String serial = serialField.getText().toString().trim().toUpperCase(Locale.US);
        if (!serial.equals(account.serial)) account.host = ""; // IP cũ chỉ đúng với SN cũ
        account.serial = serial;
        account.user = userField.getText().toString().trim();
        account.password = passwordField.getText().toString();
        try {
            account.cameras = Math.max(1, Math.min(16, Integer.parseInt(camerasField.getText().toString().trim())));
        } catch (NumberFormatException e) {
            account.cameras = 4;
        }
        if (!account.isComplete()) {
            status.setText("Điền đủ số SN, tên đăng nhập và mật khẩu");
            return;
        }

        loginButton.setEnabled(false);
        status.setText("Đang tìm đầu ghi…");
        int current = ++attempt;
        Account a = account;
        worker.execute(() -> {
            String found = a.host.isEmpty() ? Recorder.findHost(a.serial, a.port) : a.host;
            String error = found == null
                    ? "Không tìm thấy đầu ghi. Thiết bị này phải cùng mạng nhà với đầu ghi."
                    : Recorder.checkLogin(found, a.port, a.user, a.password);
            main.post(() -> {
                if (current != attempt || isDestroyed()) return;
                if (error != null) {
                    status.setText(error);
                    loginButton.setEnabled(true);
                    loginButton.requestFocus();
                    return;
                }
                host = found;
                a.save(this);
                showGrid();
            });
        });
    }

    private void showGrid() {
        closeCameras();
        screen = Screen.GRID;
        VideoGrid grid = new VideoGrid(this);
        for (int channel = 1; channel <= account.cameras; channel++) {
            CameraCell camera = new CameraCell(this, channel, Recorder.url(account, host, channel, false), true);
            int number = channel;
            camera.setOnClickListener(v -> showSingle(number));
            cells.add(camera);
            grid.addView(camera);
        }

        TextView title = new TextView(this);
        title.setText("KabeCam");
        title.setTextSize(18);
        title.setTextColor(Color.WHITE);
        LinearLayout bar = new LinearLayout(this);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setPadding(dp(12), dp(5), dp(8), dp(5));
        bar.setBackgroundColor(0xFF15181E);
        bar.addView(title, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1));
        barButton = Ui.button(this, "Xem lại", this::showPlayback);
        bar.addView(barButton, new LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, dp(36)));

        CameraCell first = cells.get(Math.min(selected, cells.size()) - 1);
        if (Ui.isTv(this)) {
            // Hình chiếm cả màn hình, các ô vừa khít 16:9 nên không còn dải đen.
            bar.setBackgroundColor(0xDD15181E);
            FrameLayout page = new FrameLayout(this);
            page.addView(grid, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
            page.addView(bar, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP));
            setContentView(page);
            barHider = new AutoHide(bar, this::hasWindowFocus, () -> {
                if (bar.hasFocus()) first.requestFocus();
            });
            barHider.poke();
        } else {
            LinearLayout page = new LinearLayout(this);
            page.setOrientation(LinearLayout.VERTICAL);
            page.addView(bar);
            page.addView(grid, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1));
            setContentView(page);
        }
        first.requestFocus();
        for (CameraCell camera : cells) camera.start();
    }

    private void showPlayback() {
        closeCameras();
        screen = Screen.PLAYBACK;
        playback = new PlaybackScreen(this, account, host, this::showGrid);
        setContentView(playback);
        playback.begin();
    }

    /** Xem một camera ở chất lượng HD. Tắt các ô khác để TV box đỡ nặng. */
    private void showSingle(int channel) {
        closeCameras();
        screen = Screen.SINGLE;
        selected = channel;
        CameraCell camera = new CameraCell(this, channel, Recorder.url(account, host, channel, true), false);
        camera.setOnClickListener(v -> showGrid());
        cells.add(camera);
        setContentView(camera);
        camera.requestFocus();
        camera.start();
    }

    private void closeCameras() {
        if (barHider != null) {
            barHider.cancel();
            barHider = null;
        }
        for (CameraCell camera : cells) camera.stop();
        cells.clear();
        if (playback != null) {
            playback.release();
            playback = null;
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (screen == Screen.PLAYBACK) {
            if (!playback.handleBack()) showGrid();
        } else if (screen == Screen.SINGLE) showGrid();
        else if (screen == Screen.GRID) showLogin();
        else super.onBackPressed();
    }

    @Override
    protected void onStart() {
        super.onStart();
        for (CameraCell camera : cells) camera.start();
        if (playback != null) playback.resume();
    }

    @Override
    protected void onStop() {
        // Về màn hình chính của TV thì ngừng tải video.
        for (CameraCell camera : cells) camera.stop();
        if (playback != null) playback.suspend();
        super.onStop();
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (barHider != null && event.getAction() == KeyEvent.ACTION_DOWN) {
            barHider.poke();
            // Thanh nút đè lên hàng ô trên cùng nên Android không coi nó là "ở phía trên": tự chuyển con trỏ.
            View focus = getCurrentFocus();
            int code = event.getKeyCode();
            if (code == KeyEvent.KEYCODE_DPAD_UP && focus instanceof CameraCell
                    && !(focus.focusSearch(View.FOCUS_UP) instanceof CameraCell)) {
                barButton.requestFocus();
                return true;
            }
            if (code == KeyEvent.KEYCODE_DPAD_DOWN && focus == barButton) {
                cells.get(Math.min(selected, cells.size()) - 1).requestFocus();
                return true;
            }
        }
        return playback != null && playback.handleKey(event) || super.dispatchKeyEvent(event);
    }

    /** Xoay máy thì giữ nguyên video đang phát, chỉ xếp lại nút. */
    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        showSystemBars();
        if (playback != null) playback.arrange();
    }

    @Override
    public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (focused) showSystemBars();
    }

    /** Nằm ngang thì ẩn thanh hệ thống cho hình to hết cỡ; cầm dọc thì để lại. */
    @SuppressWarnings("deprecation")
    private void showSystemBars() {
        boolean landscape = getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
        getWindow().getDecorView().setSystemUiVisibility(landscape
                ? View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                : View.SYSTEM_UI_FLAG_VISIBLE);
    }

    @Override
    protected void onDestroy() {
        worker.shutdownNow();
        super.onDestroy();
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
