package io.github.kabecam;

import android.app.AlertDialog;
import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.GridLayout;

import java.util.List;
import java.util.Locale;

/**
 * Chọn giờ bằng remote: một bảng 24 giờ, rồi một bảng phút (cách 5 phút).
 * Bấm ◀ ▲ ▼ ▶ để chuyển ô, OK để chọn; tới giờ bất kỳ chỉ mất vài lần bấm.
 * Giờ chưa tới thì mờ và không chọn được; giờ không có bản ghi thì mờ nhưng vẫn chọn được.
 */
final class ClockDialog {
    interface Choice {
        void onPick(int second);
    }

    private ClockDialog() {
    }

    /**
     * @param current giây đang xem
     * @param limit   quá giây này là chưa tới
     * @param spans   các lúc có ghi hình, tính bằng giây trong ngày
     */
    static void show(Context context, int current, int limit, List<int[]> spans, Choice choice) {
        FrameLayout holder = new FrameLayout(context);
        int pad = Ui.dp(context, 12);
        holder.setPadding(pad, pad / 2, pad, 0);
        AlertDialog dialog = new AlertDialog.Builder(context)
                .setTitle("Chọn giờ")
                .setView(holder)
                .setNegativeButton("Huỷ", null)
                .create();
        showHours(context, dialog, holder, current, limit, spans, choice);
        dialog.show();
    }

    private static void showHours(Context context, AlertDialog dialog, FrameLayout holder, int current, int limit,
                                  List<int[]> spans, Choice choice) {
        GridLayout grid = grid(context);
        Button focus = null;
        for (int hour = 0; hour < 24; hour++) {
            int h = hour;
            Button button = Ui.button(context, String.format(Locale.US, "%02d", hour), () -> {
                dialog.setTitle(String.format(Locale.US, "Lúc %02d giờ, chọn phút", h));
                showMinutes(context, holder, h, current, limit, spans, choice, dialog);
            });
            button.setEnabled(hour * 3600 <= limit);
            button.setAlpha(!button.isEnabled() ? 0.3f : recorded(spans, hour * 3600, hour * 3600 + 3600) ? 1f : 0.55f);
            add(context, grid, button);
            if (hour == current / 3600 && button.isEnabled()) focus = button;
        }
        holder.removeAllViews();
        holder.addView(grid);
        View start = focus != null ? focus : grid.getChildAt(0);
        holder.post(start::requestFocus); // hộp thoại chưa hiện lên màn hình thì chưa nhận con trỏ ngay được
    }

    private static void showMinutes(Context context, FrameLayout holder, int hour, int current, int limit,
                                    List<int[]> spans, Choice choice, AlertDialog dialog) {
        GridLayout grid = grid(context);
        Button focus = null;
        for (int i = 0; i < 12; i++) {
            int second = hour * 3600 + i * 300;
            Button button = Ui.button(context, String.format(Locale.US, "%02d:%02d", hour, i * 5), () -> {
                dialog.dismiss();
                choice.onPick(second);
            });
            button.setEnabled(second <= limit);
            button.setAlpha(!button.isEnabled() ? 0.3f : recorded(spans, second, second + 300) ? 1f : 0.55f);
            add(context, grid, button);
            boolean here = hour == current / 3600 && i == current / 300 % 12;
            if (button.isEnabled() && (here || focus == null)) focus = button;
        }
        holder.removeAllViews();
        holder.addView(grid);
        if (focus != null) holder.post(focus::requestFocus);
    }

    private static GridLayout grid(Context context) {
        GridLayout grid = new GridLayout(context);
        grid.setColumnCount(6);
        return grid;
    }

    private static void add(Context context, GridLayout grid, Button button) {
        GridLayout.LayoutParams size = new GridLayout.LayoutParams();
        size.width = Ui.dp(context, 68);
        size.height = Ui.dp(context, 46);
        int gap = Ui.dp(context, 3);
        size.setMargins(gap, gap, gap, gap);
        size.setGravity(Gravity.FILL);
        button.setSingleLine(true);
        grid.addView(button, size);
    }

    private static boolean recorded(List<int[]> spans, int from, int to) {
        for (int[] span : spans) {
            if (span[0] < to && span[1] > from) return true;
        }
        return false;
    }
}
