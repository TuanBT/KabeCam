package io.github.kabecam;

import android.app.UiModeManager;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.widget.Button;

/** Vài thứ giao diện dùng chung. */
final class Ui {
    /** Màu viền của thứ đang được remote chọn. */
    static final int FOCUS = 0xFFFFC107;

    /** TV hoặc TV box: điều khiển bằng remote, không có màn hình cảm ứng. */
    static boolean isTv(Context context) {
        UiModeManager modes = (UiModeManager) context.getSystemService(Context.UI_MODE_SERVICE);
        boolean television = modes != null && modes.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION;
        return television || !context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN);
    }

    static int dp(Context context, int value) {
        return Math.round(value * context.getResources().getDisplayMetrics().density);
    }

    /** Nút gọn, nền tối, có viền vàng khi remote đang chọn. */
    static Button button(Context context, String text, Runnable action) {
        Button button = new Button(context);
        button.setText(text);
        button.setTextColor(Color.WHITE);
        button.setTextSize(15);
        button.setAllCaps(false);
        button.setSingleLine(true);
        button.setStateListAnimator(null);
        button.setMinWidth(dp(context, 40));
        button.setMinimumWidth(0);
        button.setMinHeight(0);
        button.setMinimumHeight(0);
        StateListDrawable background = new StateListDrawable();
        background.addState(new int[]{android.R.attr.state_focused}, box(context, 0xFF3A404C, FOCUS));
        background.addState(new int[]{android.R.attr.state_pressed}, box(context, 0xFF4A5262, 0));
        background.addState(new int[]{}, box(context, 0xFF2A2E37, 0));
        button.setBackground(background);
        button.setPadding(dp(context, 10), 0, dp(context, 10), 0);
        button.setOnClickListener(v -> action.run());
        return button;
    }

    private static GradientDrawable box(Context context, int fill, int stroke) {
        GradientDrawable box = new GradientDrawable();
        box.setColor(fill);
        box.setCornerRadius(dp(context, 8));
        if (stroke != 0) box.setStroke(dp(context, 3), stroke);
        return box;
    }
}
