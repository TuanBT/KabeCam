package io.github.kabecam;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.util.Log;
import android.view.SurfaceView;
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
    /** Các cỡ hình mà đầu ghi bóp ngang từ 16:9 để tiết kiệm băng thông. */
    private static final List<String> SQUEEZED =
            Arrays.asList("704x576", "704x480", "352x288", "352x240", "960x576", "960x480");

    private final int channel;
    private final String url;
    private final SurfaceView video;
    private final TextView label;
    /** Bề rộng viền chọn. Video thụt vào trong vì vẽ đè lên SurfaceView sẽ bị cắt mất. */
    private final int border;
    private final GradientDrawable frame = new GradientDrawable();
    private final Runnable retry = this::start;
    private ExoPlayer player;
    private float ratio = 16f / 9;

    CameraCell(Context context, int channel, String url, boolean inGrid) {
        super(context);
        border = inGrid ? 6 : 0;
        this.channel = channel;
        this.url = url;
        setFocusable(true);
        frame.setColor(Color.BLACK);
        setBackground(frame);

        video = new SurfaceView(context);
        addView(video);

        label = new TextView(context);
        label.setTextColor(Color.WHITE);
        label.setBackgroundColor(0x99000000);
        label.setPadding(12, 4, 12, 4);
        LayoutParams corner = new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        corner.setMargins(12, 12, 12, 12);
        addView(label, corner);

        show("");
    }

    @Override
    protected void onFocusChanged(boolean focused, int direction, Rect previous) {
        super.onFocusChanged(focused, direction, previous);
        frame.setStroke(border, focused ? 0xFFFFC107 : Color.BLACK);
    }

    /** Giữ đúng tỉ lệ hình và canh giữa trong ô. */
    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        super.onLayout(changed, left, top, right, bottom);
        int width = right - left;
        int height = bottom - top;
        int w = Math.min(width - 2 * border, Math.round((height - 2 * border) * ratio));
        int h = Math.round(w / ratio);
        video.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
        int x = (width - w) / 2;
        int y = (height - h) / 2;
        video.layout(x, y, x + w, y + h);
    }

    void start() {
        removeCallbacks(retry);
        if (player != null) return;
        show("Đang kết nối…");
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
        Log.i("KabeCam", "Kênh " + channel + ": đang phát");
    }

    @Override
    public void onPlayerError(PlaybackException error) {
        Throwable cause = error.getCause();
        String detail = String.valueOf(cause == null ? error.getMessage() : cause.getMessage());
        // Không ghi detail ra log: có thể chứa địa chỉ kèm mật khẩu.
        Log.w("KabeCam", "Kênh " + channel + ": " + error.getErrorCodeName());
        stop();
        if (detail.contains("401")) {
            show("Sai mật khẩu"); // thử lại nhiều lần sẽ bị khoá tài khoản
            return;
        }
        show("Mất kết nối, đang thử lại…");
        postDelayed(retry, 5000);
    }

    private void show(String status) {
        label.setText(status.isEmpty() ? "Kênh " + channel : "Kênh " + channel + " · " + status);
    }
}
