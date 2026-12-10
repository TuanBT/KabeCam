package io.github.kabecam;

import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Ba màn hình: đăng nhập, lưới camera, một camera HD.
 * Remote: OK để phóng to hoặc thu nhỏ, Quay lại để về màn trước.
 */
public class MainActivity extends Activity {
    private enum Screen { LOGIN, GRID, SINGLE }

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<CameraCell> cells = new ArrayList<>();
    private Account account;
    private String host;
    private Screen screen = Screen.LOGIN;
    private int attempt; // để bỏ qua kết quả của lần đăng nhập cũ
    private int selected = 1;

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
        form.addView(loginButton, new LinearLayout.LayoutParams(dp(360), LayoutParams.WRAP_CONTENT));

        status = new TextView(this);
        status.setTextSize(16);
        status.setGravity(Gravity.CENTER);
        form.addView(status, new LinearLayout.LayoutParams(dp(480), LayoutParams.WRAP_CONTENT));

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.addView(form);
        setContentView(scroll);
        loginButton.requestFocus();
    }

    private EditText field(LinearLayout form, String label, String value, int type) {
        TextView name = new TextView(this);
        name.setText(label);
        form.addView(name, new LinearLayout.LayoutParams(dp(360), LayoutParams.WRAP_CONTENT));
        EditText edit = new EditText(this);
        // setSingleLine phải đứng trước: gọi sau sẽ làm mật khẩu hiện chữ rõ.
        edit.setSingleLine(true);
        edit.setInputType(type);
        edit.setImeOptions(EditorInfo.IME_ACTION_NEXT | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        edit.setText(value);
        form.addView(edit, new LinearLayout.LayoutParams(dp(360), LayoutParams.WRAP_CONTENT));
        return edit;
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
                    ? "Không tìm thấy đầu ghi. TV phải cùng mạng nhà với đầu ghi."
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
        int columns = (int) Math.ceil(Math.sqrt(account.cameras));
        int rows = (account.cameras + columns - 1) / columns;

        LinearLayout grid = new LinearLayout(this);
        grid.setOrientation(LinearLayout.VERTICAL);
        grid.setBackgroundColor(Color.BLACK);
        int channel = 1;
        for (int r = 0; r < rows; r++) {
            LinearLayout row = new LinearLayout(this);
            grid.addView(row, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1));
            for (int c = 0; c < columns; c++, channel++) {
                View cell = new View(this);
                if (channel <= account.cameras) {
                    CameraCell camera = new CameraCell(this, channel, Recorder.url(account, host, channel, false), true);
                    int number = channel;
                    camera.setOnClickListener(v -> showSingle(number));
                    cells.add(camera);
                    cell = camera;
                }
                row.addView(cell, new LinearLayout.LayoutParams(0, LayoutParams.MATCH_PARENT, 1));
            }
        }
        setContentView(grid);
        cells.get(Math.min(selected, cells.size()) - 1).requestFocus();
        for (CameraCell camera : cells) camera.start();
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
        for (CameraCell camera : cells) camera.stop();
        cells.clear();
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (screen == Screen.SINGLE) showGrid();
        else if (screen == Screen.GRID) showLogin();
        else super.onBackPressed();
    }

    @Override
    protected void onStart() {
        super.onStart();
        for (CameraCell camera : cells) camera.start();
    }

    @Override
    protected void onStop() {
        // Về màn hình chính của TV thì ngừng tải video.
        for (CameraCell camera : cells) camera.stop();
        super.onStop();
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
