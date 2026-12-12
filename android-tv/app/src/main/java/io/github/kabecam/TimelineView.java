package io.github.kabecam;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.ViewConfiguration;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Thanh thời gian của một ngày. Vạch trắng ở giữa là chỗ đang xem, xanh là có ghi hình.
 * Cảm ứng: kéo để trượt, chạm để nhảy tới, chụm hai ngón để phóng to thu nhỏ.
 * Remote: ◀ ▶ để trượt (giữ nút thì nhanh dần), dừng tay hoặc bấm OK là phát từ đó;
 * khi không đang trượt, OK để tạm dừng hoặc phát tiếp.
 */
final class TimelineView extends View {
    interface Listener {
        /** Đang trượt tới giây này, chưa phát. */
        void onScrub(int second);

        /** Chọn phát từ giây này. */
        void onPick(int second);

        void onZoom();

        /** Bấm OK khi không đang trượt. */
        void onToggle();
    }

    private static final int[] ZOOMS = {86400, 14400, 3600, 900};
    private static final String[] ZOOM_NAMES = {"24 giờ", "4 giờ", "1 giờ", "15 phút"};
    /** Mỗi lần bấm ◀ ▶ trượt bao nhiêu giây, theo mức phóng to. */
    private static final int[] KEY_STEPS = {600, 120, 30, 10};
    private static final int[] TICKS = {60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 14400, 21600};

    private final Listener listener;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Runnable commit = this::commit;
    private final ScaleGestureDetector pinch;
    private final float density;
    private List<int[]> spans = new ArrayList<>();
    private int position;
    /** Quá giây này là chưa tới (khi đang xem hôm nay). */
    private int limit = 86399;
    private int scrub = -1;
    private int zoom = 1;
    private float downX;
    private int downSecond;
    private float pinched = 1;
    private boolean dragging;
    private boolean pinching;

    TimelineView(Context context, Listener listener) {
        super(context);
        this.listener = listener;
        setFocusable(true);
        density = context.getResources().getDisplayMetrics().density;
        pinch = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
                pinched *= detector.getScaleFactor();
                if (pinched > 1.4f || pinched < 0.7f) {
                    setZoom(zoom + (pinched > 1 ? 1 : -1));
                    pinched = 1;
                }
                return true;
            }
        });
    }

    void show(List<int[]> spans, int limit) {
        this.spans = spans;
        this.limit = Math.max(0, Math.min(86399, limit));
        invalidate();
    }

    void setPosition(int second) {
        position = second;
        invalidate();
    }

    boolean isScrubbing() {
        return scrub >= 0;
    }

    String zoomName() {
        return ZOOM_NAMES[zoom];
    }

    void nextZoom() {
        setZoom((zoom + 1) % ZOOMS.length);
    }

    private void setZoom(int level) {
        zoom = Math.max(0, Math.min(ZOOMS.length - 1, level));
        invalidate();
        listener.onZoom();
    }

    private int center() {
        return scrub >= 0 ? scrub : position;
    }

    private float x(int second) {
        return getWidth() / 2f + (second - center()) * (float) getWidth() / ZOOMS[zoom];
    }

    @Override
    protected void onDraw(Canvas canvas) {
        float width = getWidth();
        float height = getHeight();
        float top = 4 * density;
        float bottom = height - 19 * density;

        paint.setStyle(Paint.Style.FILL);
        paint.setColor(0xFF333842);
        bar(canvas, 0, 86400, top, bottom);
        paint.setColor(0xFF4CAF50);
        for (int[] span : spans) bar(canvas, span[0], span[1], top, bottom);

        int every = TICKS[TICKS.length - 1];
        for (int tick : TICKS) {
            if (tick * width / ZOOMS[zoom] >= 56 * density) {
                every = tick;
                break;
            }
        }
        paint.setColor(0xFFB0B6C3);
        paint.setTextSize(11 * density);
        paint.setTextAlign(Paint.Align.CENTER);
        for (int t = Math.max(0, (center() - ZOOMS[zoom] / 2) / every * every); t <= 86400 && x(t) <= width; t += every) {
            canvas.drawRect(x(t), bottom, x(t) + density, bottom + 4 * density, paint);
            canvas.drawText(String.format(Locale.US, "%02d:%02d", t / 3600, t / 60 % 60), x(t), height - 4 * density, paint);
        }

        paint.setColor(Color.WHITE);
        canvas.drawRect(width / 2 - density, 0, width / 2 + density, bottom + 4 * density, paint);

        if (isFocused()) {
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(3 * density);
            paint.setColor(Ui.FOCUS);
            canvas.drawRect(1.5f * density, 1.5f * density, width - 1.5f * density, height - 1.5f * density, paint);
        }
    }

    private void bar(Canvas canvas, int from, int to, float top, float bottom) {
        float left = Math.max(0, x(from));
        float right = Math.min(getWidth(), x(to));
        if (right > left) canvas.drawRect(left, top, right, bottom, paint);
    }

    private void scrubTo(int second) {
        scrub = Math.max(0, Math.min(limit, second));
        invalidate();
        listener.onScrub(scrub);
    }

    private void commit() {
        removeCallbacks(commit);
        if (scrub < 0) return;
        int picked = scrub;
        scrub = -1;
        position = picked;
        invalidate();
        listener.onPick(picked);
    }

    private void cancel() {
        scrub = -1;
        invalidate();
        listener.onScrub(position);
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        pinch.onTouchEvent(event);
        float secondsPerPixel = (float) ZOOMS[zoom] / getWidth();
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                removeCallbacks(commit);
                getParent().requestDisallowInterceptTouchEvent(true);
                downX = event.getX();
                downSecond = center();
                dragging = false;
                pinching = false;
                break;
            case MotionEvent.ACTION_POINTER_DOWN:
                pinching = true;
                cancel();
                break;
            case MotionEvent.ACTION_MOVE:
                float moved = event.getX() - downX;
                if (!pinching && (dragging || Math.abs(moved) > ViewConfiguration.get(getContext()).getScaledTouchSlop())) {
                    dragging = true;
                    scrubTo(downSecond - Math.round(moved * secondsPerPixel));
                }
                break;
            case MotionEvent.ACTION_UP:
                if (pinching) break;
                if (!dragging) scrubTo(center() + Math.round((event.getX() - getWidth() / 2f) * secondsPerPixel));
                commit();
                break;
            case MotionEvent.ACTION_CANCEL:
                cancel();
                break;
            default:
                break;
        }
        return true;
    }

    @Override
    public boolean onKeyDown(int code, KeyEvent event) {
        if (code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT) {
            // Bấm từng cái thì trượt từng bước nhỏ; giữ nút thì nhanh dần để qua cả giờ trong vài giây.
            int held = event.getRepeatCount();
            int boost = held > 20 ? 30 : held > 10 ? 10 : held > 3 ? 3 : 1;
            int step = KEY_STEPS[zoom] * boost;
            removeCallbacks(commit);
            scrubTo(center() + (code == KeyEvent.KEYCODE_DPAD_LEFT ? -step : step));
            postDelayed(commit, 900);
            return true;
        }
        if (code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER) {
            if (event.getRepeatCount() == 0) {
                if (scrub >= 0) commit();
                else listener.onToggle();
            }
            return true;
        }
        return super.onKeyDown(code, event);
    }

    @Override
    protected void onFocusChanged(boolean focused, int direction, Rect previous) {
        super.onFocusChanged(focused, direction, previous);
        invalidate();
    }
}
