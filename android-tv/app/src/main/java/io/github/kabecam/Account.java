package io.github.kabecam;

import android.content.Context;
import android.content.SharedPreferences;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

/** Thông tin đăng nhập: lấy từ lần đăng nhập trước, hoặc từ account.env gắn sẵn trong bản riêng. */
final class Account {
    String serial = "";
    /** Để trống thì app tự tìm theo SN. */
    String host = "";
    int port = 554;
    /** Cổng web của đầu ghi, dùng để tìm bản ghi khi xem lại. */
    int httpPort = 80;
    String user = "admin";
    String password = "";
    int cameras = 4;

    boolean isComplete() {
        return !user.isEmpty() && !password.isEmpty() && !(serial.isEmpty() && host.isEmpty());
    }

    static Account load(Context context) {
        Account a = bundled(context);
        SharedPreferences saved = context.getSharedPreferences("account", Context.MODE_PRIVATE);
        a.serial = saved.getString("serial", a.serial);
        a.host = saved.getString("host", a.host);
        a.port = saved.getInt("port", a.port);
        a.httpPort = saved.getInt("httpPort", a.httpPort);
        a.user = saved.getString("user", a.user);
        a.password = saved.getString("password", a.password);
        a.cameras = saved.getInt("cameras", a.cameras);
        return a;
    }

    void save(Context context) {
        context.getSharedPreferences("account", Context.MODE_PRIVATE).edit()
                .putString("serial", serial)
                .putString("host", host)
                .putInt("port", port)
                .putInt("httpPort", httpPort)
                .putString("user", user)
                .putString("password", password)
                .putInt("cameras", cameras)
                .apply();
    }

    private static Account bundled(Context context) {
        Account a = new Account();
        Map<String, String> env = new HashMap<>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                context.getAssets().open("account.env"), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                line = line.trim();
                int eq = line.indexOf('=');
                if (line.startsWith("#") || eq < 0) continue;
                String value = line.substring(eq + 1).trim();
                if (value.length() >= 2 && (value.startsWith("\"") && value.endsWith("\"")
                        || value.startsWith("'") && value.endsWith("'"))) {
                    value = value.substring(1, value.length() - 1);
                }
                env.put(line.substring(0, eq).trim(), value);
            }
        } catch (IOException e) {
            return a; // bản công khai không có file này
        }
        a.serial = get(env, "SN", "").toUpperCase(java.util.Locale.US);
        a.host = get(env, "CAMERA_HOST", "");
        a.user = get(env, "CAMERA_USER", "admin");
        a.password = get(env, "CAMERA_PASSWORD", "");
        try {
            a.port = Integer.parseInt(get(env, "CAMERA_PORT", "554"));
            a.httpPort = Integer.parseInt(get(env, "CAMERA_HTTP_PORT", "80"));
        } catch (NumberFormatException ignored) {
            // giữ cổng mặc định
        }
        String channels = get(env, "CAMERA_CHANNELS", "");
        if (!channels.isEmpty()) a.cameras = channels.split(",").length;
        return a;
    }

    private static String get(Map<String, String> env, String key, String fallback) {
        String value = env.get(key);
        return value == null || value.isEmpty() ? fallback : value;
    }
}
