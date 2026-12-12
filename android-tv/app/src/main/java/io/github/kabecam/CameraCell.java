package io.github.kabecam;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.util.Log;
import android.util.TypedValue;
import android.view.SurfaceView;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.TextView;

import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.rtsp.RtspMediaSource;

import java.util.Arrays;
import java.util.List;

/** Một ô camera. Ô đang được remote chọn có viền vàng. */
final class CameraCell extends FrameLayout implements Player.Listener {
    /** Báo cho màn xem lại biết luồng bản ghi trong ô này ra sao. */
    interface Recording {
        void onFirstFrame(CameraCell cell);

        /** Luồng đã dừng. error là null nếu đầu ghi phát hết đoạn. */
        void onStopped(CameraCell cell, PlaybackException error);
    }

    /** Các cỡ hình mà đầu ghi bóp ngang từ 16:9 để tiết kiệm băng thông. */
    private static final List<String> SQUEEZED =
            Arrays.asList("704x576", "704x480", "352x288", "352x240", "960x576", "960x480");

    private final int channel;
    private String url;
    /** Khác null khi ô đang phát bản ghi: có lỗi thì báo lại chứ không tự thử. */
    private Recording recording;
    private boolean frozen;
    private final SurfaceView video;
    private final TextView label;
    /** Bề rộng viền chọn, vẽ đè lên mép hình để hình được to hết cỡ. */
    private final int border;
    private final GradientDrawable ring = new GradientDrawable();
    private final Runnable retry = this::start;
    private ExoPlayer player;
    private float ratio = 16f / 9;

    CameraCell(Context context, int channel, String url, boolean inGrid) {
        super(context);
        border = inGrid ? Ui.dp(context, 3) : 0;
        this.channel = channel;
        this.url = url;
        setFocusable(true);
        setBackgroundColor(Color.BLACK);

        video = new SurfaceView(context);
        addView(video);

        ring.setColor(Color.TRANSPARENT);
        View outline = new View(context);
        outline.setBackground(ring);
        addView(outline, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // Chỉ một con số nhỏ ở góc, đủ để biết đang xem camera nào.
        label = new TextView(context);
        label.setTextColor(Color.WHITE);
        label.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        label.setSingleLine(true);
        GradientDrawable badge = new GradientDrawable();
        badge.setColor(0x99000000);
        badge.setCornerRadius(Ui.dp(context, 3));
        label.setBackground(badge);
        label.setPadding(Ui.dp(context, 5), Ui.dp(context, 1), Ui.dp(context, 5), Ui.dp(context, 1));
        LayoutParams corner = new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        int gap = Ui.dp(context, 6);
        corner.setMargins(gap, gap, gap, gap);
        addView(label, corner);

        show("");
    }

    @Override
    protected void onFocusChanged(boolean focused, int direction, Rect previous) {
        super.onFocusChanged(focused, direction, previous);
        ring.setStroke(border, focused ? Ui.FOCUS : Color.TRANSPARENT);
    }

    /** Giữ đúng tỉ lệ hình và canh giữa trong ô. */
    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        super.onLayout(changed, left, top, right, bottom);
        int width = right - left;
        int height = bottom - top;
        int w = Math.min(width, Math.round(height * ratio));
        int h = Math.round(w / ratio);
        video.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
        int x = (width - w) / 2;
        int y = (height - h) / 2;
        video.layout(x, y, x + w, y + h);
    }

    void playRecording(String url, Recording listener) {
        stop();
        this.url = url;
        recording = listener;
        start();
    }

    /** Dừng lại ở hình đang xem. */
    void freeze() {
        frozen = true;
        if (player != null) player.setPlayWhenReady(false);
    }

    long positionMs() {
        return player == null ? 0 : player.getCurrentPosition();
    }

    long bufferedMs() {
        return player == null ? 0 : player.getTotalBufferedDuration();
    }

    void start() {
        removeCallbacks(retry);
        if (player != null || url == null) return;
        frozen = false;
        show(recording == null ? "Đang kết nối…" : "Đang tải…");
        player = new ExoPlayer.Builder(getContext())
                .setLoadControl(new DefaultLoadControl.Builder().setBufferDurationsMs(1000, 5000, 500, 1000).build())
                .build();
        player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true)
                .build());
        player.addListener(this);
        player.setVideoSurfaceView(video);
        player.setMediaSource(new RtspMediaSource.Factory()
                .setForceUseRtpTcp(true)
                .createMediaSource(MediaItem.fromUri(url)));
        player.prepare();
        player.play();
    }

    void stop() {
        removeCallbacks(retry);
        if (player != null) {
            player.release();
            player = null;
        }
    }

    @Override
    public void onVideoSizeChanged(VideoSize size) {
        if (size.width == 0 || size.height == 0) return;
        ratio = SQUEEZED.contains(size.width + "x" + size.height) ? 16f / 9 : (float) size.width / size.height;
        requestLayout();
    }

    @Override
    public void onRenderedFirstFrame() {
        show("");
        Log.i("KabeCam", "Kênh " + channel + ": đang phát" + (recording == null ? "" : " bản ghi"));
        if (recording != null && !frozen) recording.onFirstFrame(this);
    }

    @Override
    public void onPlaybackStateChanged(int state) {
        if (state == Player.STATE_ENDED && recording != null && !frozen) recording.onStopped(this, null);
    }

    static boolean isWrongPassword(PlaybackException error) {
        Throwable cause = error.getCause();
        return String.valueOf(cause == null ? error.getMessage() : cause.getMessage()).contains("401");
    }

    @Override
    public void onPlayerError(PlaybackException error) {
        // Không ghi nội dung lỗi ra log: có thể chứa địa chỉ kèm mật khẩu.
        Log.w("KabeCam", "Kênh " + channel + ": " + error.getErrorCodeName());
        if (recording != null) {
            if (frozen) return; // đã tạm dừng, đầu ghi ngắt phiên cũng không sao
            stop();
            recording.onStopped(this, error);
            return;
        }
        stop();
        if (isWrongPassword(error)) {
            show("Sai mật khẩu"); // thử lại nhiều lần sẽ bị khoá tài khoản
            return;
        }
        show("Mất kết nối, đang thử lại…");
        postDelayed(retry, 5000);
    }

    void show(String status) {
        label.setText(status.isEmpty() ? String.valueOf(channel) : channel + " · " + status);
    }
}
