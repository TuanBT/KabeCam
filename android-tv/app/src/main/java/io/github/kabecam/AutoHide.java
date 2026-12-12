package io.github.kabecam;

import android.os.Handler;
import android.os.Looper;
import android.view.View;

/**
 * Thanh nút trên TV: mờ đi khi không ai bấm để hình được to hết cỡ, bấm phím nào là hiện lại.
 * Thanh chỉ mờ chứ không biến mất, nên nút vẫn đứng yên chỗ cũ và remote vẫn dùng bình thường.
 */
final class AutoHide {
    interface Check {
        boolean ok();
    }

    private static final long DELAY = 5000;

    private final View view;
    private final Check mayHide;
    private final Runnable beforeHide;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable hide = this::hide;
    private boolean shown = true;

    /** `mayHide` trả về false (ví dụ đang tạm dừng) thì cứ để thanh hiện, một giây sau hỏi lại. */
    AutoHide(View view, Check mayHide, Runnable beforeHide) {
        this.view = view;
        this.mayHide = mayHide;
        this.beforeHide = beforeHide;
    }

    boolean isShown() {
        return shown;
    }

    /** Có người vừa bấm phím: hiện thanh và đếm lại từ đầu. */
    void poke() {
        handler.removeCallbacks(hide);
        if (!shown) {
            shown = true;
            view.animate().cancel();
            view.animate().alpha(1).setDuration(120).start();
        }
        handler.postDelayed(hide, DELAY);
    }

    private void hide() {
        if (!mayHide.ok()) {
            handler.postDelayed(hide, 1000);
            return;
        }
        beforeHide.run();
        shown = false;
        view.animate().cancel();
        view.animate().alpha(0).setDuration(300).start();
    }

    void cancel() {
        handler.removeCallbacks(hide);
        view.animate().cancel();
    }
}
