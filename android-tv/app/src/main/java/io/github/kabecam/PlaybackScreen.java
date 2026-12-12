package io.github.kabecam;

import android.app.AlertDialog;
import android.app.DatePickerDialog;
import android.app.TimePickerDialog;
import android.content.Context;
import android.graphics.Color;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.media3.common.PlaybackException;

import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Date;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Màn xem lại: video, và nút điều khiển (chọn camera, chọn ngày, thanh thời gian).
 * Điện thoại: nút nằm dưới video. TV: video chiếm cả màn hình, nút nằm đè lên và tự mờ đi.
 * Mọi camera đang hiện phát cùng một thời điểm.
 */
final class PlaybackScreen extends LinearLayout implements CameraCell.Recording, TimelineView.Listener {
    private static final int[] SPEEDS = {1, 2, 4, 8};
    private static final String WRONG_PASSWORD = "Sai tên đăng nhập hoặc mật khẩu (hoặc tài khoản đang bị khoá)";

    /** Một camera trong lần phát hiện tại. */
    private static final class Track {
        SpeedRelay relay; // chỉ có khi tua nhanh
        boolean hasFrame;
        boolean done;
        boolean reachedEnd;
        /** Số giây bản ghi đã xem, tính từ lúc bắt đầu phát. */
        double progress;
        long movedAt = SystemClock.elapsedRealtime();
    }

    private final Account account;
    private final String host;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<Integer, CameraCell> cameras = new HashMap<>();
    private final Map<CameraCell, Track> tracks = new LinkedHashMap<>();
    private final Map<Integer, List<int[]>> spans = new HashMap<>();
    /** Các kênh người dùng chọn xem, theo thứ tự. */
    private final List<Integer> chosen = new ArrayList<>();
    private final Runnable tick = this::tick;
    private final boolean tv;
    private AutoHide hider;

    private final VideoGrid grid;
    private final TextView message;
    private final LinearLayout controls;
    private final TimelineView timeline;
    private final Button liveButton;
    private final Button channelsButton;
    private final Button previousButton;
    private final Button dateButton;
    private final Button nextButton;
    private final Button rewindButton;
    private final Button playButton;
    private final Button forwardButton;
    private final Button speedButton;
    private final Button timeButton;
    private final Button zoomButton;

    private int zoomed;       // kênh đang phóng to, 0 là không
    private long day;         // 0 giờ của ngày đang xem
    private long clockOffset; // giờ đầu ghi trừ giờ máy này
    private boolean loaded;
    private int position;     // giây trong ngày
    private int startedAt;
    private int segmentEnd;
    private int speed = 1;
    private boolean playing;
    private boolean hidden;       // app đang ở nền
    private boolean playOnReturn;
    private int generation;       // bỏ qua kết quả tìm kiếm cũ
    private int session;          // đổi mỗi lần dừng phát
    private int retries;
    private int ticks;

    PlaybackScreen(Context context, Account account, String host, Runnable backToLive) {
        super(context);
        this.account = account;
        this.host = host;
        tv = Ui.isTv(context);
        setOrientation(VERTICAL);
        setBackgroundColor(Color.BLACK);

        grid = new VideoGrid(context);
        message = new TextView(context);
        message.setTextColor(Color.WHITE);
        message.setTextSize(17);
        message.setGravity(Gravity.CENTER);
        message.setBackgroundColor(0xCC000000);
        int pad = Ui.dp(context, 14);
        message.setPadding(pad, pad, pad, pad);
        FrameLayout video = new FrameLayout(context);
        video.addView(grid);
        video.addView(message, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
        addView(video, new LayoutParams(LayoutParams.MATCH_PARENT, 0, 1));

        controls = new LinearLayout(context);
        controls.setOrientation(VERTICAL);
        controls.setPadding(Ui.dp(context, 6), Ui.dp(context, 4), Ui.dp(context, 6), Ui.dp(context, 4));
        if (tv) {
            controls.setBackgroundColor(0xDD15181E);
            video.addView(controls, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));
            hider = new AutoHide(controls, () -> playing && hasWindowFocus(), this::parkFocus);
            hider.poke();
        } else {
            controls.setBackgroundColor(0xFF15181E);
            addView(controls, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        }

        timeline = new TimelineView(context, this);
        liveButton = Ui.button(context, "Trực tiếp", backToLive);
        channelsButton = Ui.button(context, "", this::chooseChannels);
        previousButton = Ui.button(context, "‹", () -> changeDay(addDays(day, -1)));
        dateButton = Ui.button(context, "…", this::chooseDate);
        nextButton = Ui.button(context, "›", () -> changeDay(addDays(day, 1)));
        rewindButton = Ui.button(context, "−10s", () -> seek(-10));
        playButton = Ui.button(context, "▶", this::togglePause);
        forwardButton = Ui.button(context, "+10s", () -> seek(10));
        speedButton = Ui.button(context, "1×", this::nextSpeed);
        timeButton = Ui.button(context, "--:--:--", this::chooseTime);
        zoomButton = Ui.button(context, timeline.zoomName(), timeline::nextZoom);
        previousButton.setContentDescription("Ngày trước");
        nextButton.setContentDescription("Ngày sau");

        loadChoice();
        updateChannelsButton();
        showCameras();
        arrange();
    }

    /** Xếp nút theo bề ngang màn hình: nằm ngang thì một hàng, cầm dọc thì ba hàng cho dễ bấm. */
    void arrange() {
        View focused = findFocus();
        for (View view : new View[]{liveButton, channelsButton, previousButton, dateButton, nextButton, rewindButton,
                playButton, forwardButton, speedButton, timeButton, zoomButton, timeline}) {
            if (view.getParent() != null) ((ViewGroup) view.getParent()).removeView(view);
        }
        controls.removeAllViews();
        if (getResources().getConfiguration().screenWidthDp >= 800) {
            LinearLayout row = row(38);
            for (View view : new View[]{liveButton, channelsButton, null, previousButton, dateButton, nextButton, null,
                    rewindButton, playButton, forwardButton, speedButton, null, timeButton, zoomButton}) {
                if (view == null) {
                    row.addView(new View(getContext()), new LayoutParams(Ui.dp(getContext(), 8), 1));
                } else {
                    add(row, view, 0);
                }
            }
            addTimeline(48);
        } else {
            LinearLayout first = row(44);
            add(first, liveButton, 2);
            add(first, channelsButton, 2.4f);
            add(first, zoomButton, 1.6f);
            LinearLayout second = row(44);
            add(second, previousButton, 1);
            add(second, dateButton, 2.4f);
            add(second, nextButton, 1);
            add(second, timeButton, 2.2f);
            LinearLayout third = row(52);
            add(third, rewindButton, 1);
            add(third, playButton, 1.4f);
            add(third, forwardButton, 1);
            add(third, speedButton, 1);
            addTimeline(68);
        }
        if (focused != null) focused.requestFocus();
    }

    private LinearLayout row(int height) {
        LinearLayout row = new LinearLayout(getContext());
        row.setGravity(Gravity.CENTER);
        controls.addView(row, new LayoutParams(LayoutParams.MATCH_PARENT, Ui.dp(getContext(), height)));
        return row;
    }

    /** weight 0: nút rộng vừa chữ. */
    private void add(LinearLayout row, View view, float weight) {
        LayoutParams size = new LayoutParams(weight == 0 ? LayoutParams.WRAP_CONTENT : 0, LayoutParams.MATCH_PARENT, weight);
        int gap = Ui.dp(getContext(), 3);
        size.setMargins(gap, gap, gap, gap);
        row.addView(view, size);
    }

    private void addTimeline(int height) {
        controls.addView(timeline, new LayoutParams(LayoutParams.MATCH_PARENT, Ui.dp(getContext(), height)));
    }

    // Bắt đầu, tìm bản ghi

    /** Xem giờ đầu ghi, rồi phát từ 5 phút trước. */
    void begin() {
        timeline.requestFocus();
        showMessage("Đang tìm bản ghi…");
        int current = generation;
        worker.execute(() -> {
            Long offset = Recordings.clockOffset(account, host);
            main.post(() -> {
                if (current != generation) return;
                if (offset == null) {
                    showMessage(WRONG_PASSWORD);
                    return;
                }
                clockOffset = offset;
                long recent = recorderNow() - 300_000;
                day = startOfDay(recent);
                setPosition((int) ((recent - day) / 1000));
                load();
            });
        });
    }

    /** Hỏi những lúc có ghi hình của ngày đang xem, rồi phát từ `position`. */
    private void load() {
        halt();
        int current = ++generation;
        long asked = day;
        loaded = false;
        spans.clear();
        updateDateButton();
        refreshTimeline();
        showMessage("Đang tìm bản ghi…");
        worker.execute(() -> {
            Map<Integer, Recordings.Search> results = Recordings.searchAll(account, host, asked);
            main.post(() -> {
                if (current != generation) return;
                for (Recordings.Search result : results.values()) {
                    if (result.wrongPassword) {
                        showMessage(WRONG_PASSWORD);
                        return;
                    }
                }
                store(results);
                loaded = true;
                if (shownSpans().isEmpty()) showMessage("Không có bản ghi ngày này");
                else play(position, false);
            });
        });
    }

    private void store(Map<Integer, Recordings.Search> results) {
        int elapsed = (int) Math.max(0, Math.min(86400, (recorderNow() - day) / 1000));
        StringBuilder summary = new StringBuilder("Bản ghi:");
        for (int channel = 1; channel <= account.cameras; channel++) {
            Recordings.Search result = results.get(channel);
            List<int[]> found = result == null ? null : result.spans;
            summary.append(" kênh ").append(channel).append(found == null ? " không hỏi được," : " " + found.size() + " đoạn,");
            if (found == null) {
                // Không hỏi được thì coi như có ghi hình cả ngày, tới thời điểm hiện tại.
                found = new ArrayList<>();
                if (elapsed > 0) found.add(new int[]{0, elapsed});
            }
            spans.put(channel, found);
        }
        Log.i("KabeCam", summary.toString());
        refreshTimeline();
    }

    // Phát

    private List<Integer> shownChannels() {
        List<Integer> shown = new ArrayList<>();
        if (zoomed != 0) shown.add(zoomed);
        else shown.addAll(chosen);
        return shown;
    }

    private List<int[]> shownSpans() {
        List<int[]> all = new ArrayList<>();
        for (int channel : shownChannels()) {
            List<int[]> found = spans.get(channel);
            if (found != null) all.addAll(found);
        }
        return Recordings.merge(all);
    }

    /**
     * Chọn chỗ phát: đúng giờ nếu có bản ghi; rơi vào chỗ trống thì sang đoạn kế tiếp
     * (hoặc cuối đoạn trước, khi đang lùi); quá đoạn cuối thì xem 30 giây cuối.
     * Trả về {giây bắt đầu phát, giây cuối của đoạn}, null nếu không có bản ghi.
     */
    private int[] place(int second, boolean backwards) {
        second = Math.max(0, Math.min(86399, second));
        List<int[]> found = shownSpans();
        int[] before = null;
        int[] after = null;
        for (int[] span : found) {
            if (second >= span[0] && second < span[1]) return new int[]{second, span[1]};
            if (span[1] <= second) before = span;
            else if (after == null && span[0] > second) after = span;
        }
        if (backwards && before != null) return new int[]{Math.max(before[0], before[1] - 10), before[1]};
        if (after != null) return after.clone();
        if (before != null) return new int[]{Math.max(before[0], before[1] - 30), before[1]};
        return null;
    }

    private void play(int second, boolean backwards) {
        int[] place = place(second, backwards);
        if (place == null) return;
        halt();
        showMessage("");
        showCameras();
        startedAt = place[0];
        segmentEnd = Math.min(place[1], 86399);
        setPosition(startedAt);
        if (hidden) {
            playOnReturn = true;
            return;
        }
        Log.i("KabeCam", "Xem lại từ " + clockText(startedAt) + " tới " + clockText(segmentEnd) + ", tốc độ " + speed + "×");
        long from = day + startedAt * 1000L;
        long to = day + Math.max(segmentEnd, startedAt + 1) * 1000L;
        for (int channel : shownChannels()) {
            CameraCell cell = camera(channel);
            Track track = new Track();
            String url = null;
            if (speed > 1) {
                try {
                    track.relay = new SpeedRelay(host, account.port, speed);
                    url = Recorder.playbackUrl(account, "127.0.0.1", track.relay.port, channel, from, to);
                } catch (IOException e) {
                    Log.w("KabeCam", "Không mở được trạm tua nhanh: " + e.getMessage());
                }
            }
            if (url == null) url = Recorder.playbackUrl(account, host, account.port, channel, from, to);
            tracks.put(cell, track);
            cell.playRecording(url, this);
        }
        playing = true;
        playButton.setText("❚❚");
        if (hider != null) hider.poke();
        main.postDelayed(tick, 500);
    }

    /** Mỗi nửa giây: cập nhật giờ đang xem, và nhận ra camera đã phát hết đoạn. */
    private void tick() {
        if (!playing) return;
        int current = session;
        long now = SystemClock.elapsedRealtime();
        double furthest = -1;
        for (Map.Entry<CameraCell, Track> entry : new ArrayList<>(tracks.entrySet())) {
            CameraCell cell = entry.getKey();
            Track track = entry.getValue();
            if (track.done) continue;
            if (track.hasFrame) {
                double progress = track.relay == null
                        ? cell.positionMs() / 1000.0
                        : track.relay.seconds() - cell.bufferedMs() / 1000.0 * speed;
                if (progress > track.progress + 0.1) {
                    track.progress = progress;
                    track.movedAt = now;
                }
                furthest = Math.max(furthest, track.progress);
            }
            boolean atEnd = startedAt + track.progress >= segmentEnd - 1;
            // Đầu ghi không phải lúc nào cũng báo khi phát hết: hình đứng yên lâu thì coi như xong.
            // Đã sát cuối đoạn thì khỏi chờ lâu.
            int patience = !track.hasFrame ? 15000 : nearEnd(track) ? 3000 : 8000;
            if (atEnd || now - track.movedAt > patience) {
                finish(cell, track, nearEnd(track));
                if (current != session) return;
            }
        }
        if (furthest >= 0) {
            if (furthest > 5) retries = 0;
            if (!timeline.isScrubbing()) setPosition((int) Math.min(segmentEnd, startedAt + furthest));
        }
        if (++ticks % 10 == 0) Log.i("KabeCam", "Đang xem " + clockText(position));
        main.postDelayed(tick, 500);
    }

    private boolean nearEnd(Track track) {
        return track.hasFrame && startedAt + track.progress >= segmentEnd - 15;
    }

    @Override
    public void onFirstFrame(CameraCell cell) {
        Track track = tracks.get(cell);
        if (track == null) return;
        track.hasFrame = true;
        track.movedAt = SystemClock.elapsedRealtime();
    }

    @Override
    public void onStopped(CameraCell cell, PlaybackException error) {
        Track track = tracks.get(cell);
        if (track == null || track.done) return;
        if (error != null && CameraCell.isWrongPassword(error)) {
            halt();
            showMessage(WRONG_PASSWORD);
            return;
        }
        // Mã 4xxx: máy không giải mã nổi, thường do mở quá nhiều hình HD cùng lúc.
        if (error != null && error.errorCode / 1000 == 4 && tracks.size() > 1) {
            cell.show("Máy không phát nổi, hãy chọn ít camera hơn");
        } else if (!track.hasFrame) {
            cell.show("Không có bản ghi lúc này");
        }
        finish(cell, track, error == null ? track.hasFrame : nearEnd(track));
    }

    private void finish(CameraCell cell, Track track, boolean reachedEnd) {
        track.done = true;
        track.reachedEnd = reachedEnd;
        cell.freeze(); // giữ hình cuối
        boolean anyReachedEnd = false;
        boolean anyFrame = false;
        for (Track other : tracks.values()) {
            if (!other.done) return;
            anyReachedEnd |= other.reachedEnd;
            anyFrame |= other.hasFrame;
        }
        // Tất cả camera đã dừng.
        halt();
        if (anyReachedEnd) {
            continueAfter(segmentEnd);
        } else if (anyFrame && retries < 3) {
            // Đứt giữa chừng: phát tiếp từ chỗ đang xem.
            retries++;
            play(position, false);
        } else {
            showMessage("Không phát được lúc này. Bấm ▶ để thử lại.");
        }
    }

    private boolean playNextAfter(int end) {
        for (int[] span : shownSpans()) {
            if (span[0] >= end) {
                play(span[0], false);
                return true;
            }
        }
        return false;
    }

    /** Hết một đoạn ghi hình: sang đoạn kế tiếp. Hôm nay thì có thể đã có thêm bản ghi mới. */
    private void continueAfter(int end) {
        if (playNextAfter(end)) return;
        if (day != startOfDay(recorderNow())) {
            showMessage("Hết bản ghi của ngày này");
            return;
        }
        int current = ++generation;
        long asked = day;
        worker.execute(() -> {
            Map<Integer, Recordings.Search> results = Recordings.searchAll(account, host, asked);
            main.post(() -> {
                if (current != generation) return;
                store(results);
                for (int[] span : shownSpans()) {
                    if (span[1] > end + 5) {
                        play(end, false);
                        return;
                    }
                }
                showMessage("Đã xem tới lúc mới nhất");
            });
        });
    }

    /** Dừng mọi camera. */
    private void halt() {
        session++;
        main.removeCallbacks(tick);
        for (Map.Entry<CameraCell, Track> entry : tracks.entrySet()) {
            entry.getKey().stop();
            if (entry.getValue().relay != null) entry.getValue().relay.close();
        }
        tracks.clear();
        playing = false;
        playButton.setText("▶");
    }

    // Điều khiển

    private void togglePause() {
        if (!loaded) {
            begin();
        } else if (playing) {
            // Giữ nguyên hình; bấm phát lại sẽ mở phiên mới từ đúng chỗ này.
            session++;
            main.removeCallbacks(tick);
            for (Map.Entry<CameraCell, Track> entry : tracks.entrySet()) {
                entry.getKey().freeze();
                if (entry.getValue().relay != null) entry.getValue().relay.close();
            }
            playing = false;
            playButton.setText("▶");
        } else {
            retries = 0;
            play(position, false);
        }
    }

    private void jump(int second, boolean backwards) {
        if (!loaded) return;
        retries = 0;
        if (shownSpans().isEmpty()) {
            halt();
            showCameras();
            setPosition(second);
            showMessage("Không có bản ghi");
            return;
        }
        play(second, backwards);
    }

    private void seek(int delta) {
        jump(position + delta, delta < 0);
    }

    private void nextSpeed() {
        int i = 0;
        while (SPEEDS[i] != speed) i++;
        speed = SPEEDS[(i + 1) % SPEEDS.length];
        speedButton.setText(speed + "×");
        if (playing) play(position, false);
    }

    /** Bấm vào một camera để phóng to, bấm lần nữa để về như cũ. */
    private void zoom(int channel) {
        if (zoomed == 0 && chosen.size() < 2) return;
        zoomed = zoomed == 0 ? channel : 0;
        selectionChanged();
        camera(channel).requestFocus();
    }

    private void selectionChanged() {
        halt();
        updateChannelsButton();
        showCameras();
        refreshTimeline();
        jump(position, false);
    }

    private void chooseChannels() {
        String[] names = new String[account.cameras];
        boolean[] checked = new boolean[account.cameras];
        for (int i = 0; i < account.cameras; i++) {
            names[i] = "Kênh " + (i + 1);
            checked[i] = chosen.contains(i + 1);
        }
        new AlertDialog.Builder(getContext())
                .setTitle("Chọn camera")
                .setMultiChoiceItems(names, checked, (dialog, i, on) -> checked[i] = on)
                .setPositiveButton("Xong", (dialog, which) -> choose(checked))
                .setNeutralButton("Tất cả", (dialog, which) -> {
                    for (int i = 0; i < checked.length; i++) checked[i] = true;
                    choose(checked);
                })
                .setNegativeButton("Huỷ", null)
                .show();
    }

    private void choose(boolean[] checked) {
        List<Integer> next = new ArrayList<>();
        for (int i = 0; i < checked.length; i++) {
            if (checked[i]) next.add(i + 1);
        }
        if (next.isEmpty() || (next.equals(chosen) && zoomed == 0)) return;
        chosen.clear();
        chosen.addAll(next);
        zoomed = 0;
        saveChoice();
        selectionChanged();
    }

    private void loadChoice() {
        String saved = getContext().getSharedPreferences("playback", Context.MODE_PRIVATE).getString("channels", "");
        for (String part : saved.split(",")) {
            for (int channel = 1; channel <= account.cameras; channel++) {
                if (part.equals(String.valueOf(channel))) chosen.add(channel);
            }
        }
        if (chosen.isEmpty()) {
            for (int channel = 1; channel <= account.cameras; channel++) chosen.add(channel);
        }
    }

    private void saveChoice() {
        StringBuilder text = new StringBuilder();
        if (chosen.size() < account.cameras) {
            for (int channel : chosen) text.append(channel).append(',');
        }
        getContext().getSharedPreferences("playback", Context.MODE_PRIVATE).edit()
                .putString("channels", text.toString()).apply();
    }

    private void changeDay(long newDay) {
        if (day == 0 || newDay > startOfDay(recorderNow())) return;
        day = newDay;
        load();
    }

    private void chooseDate() {
        if (day == 0) return;
        if (tv) {
            chooseRecentDay();
            return;
        }
        Calendar shown = Calendar.getInstance();
        shown.setTimeInMillis(day);
        DatePickerDialog dialog = new DatePickerDialog(getContext(), (picker, year, month, date) -> {
            Calendar picked = Calendar.getInstance();
            picked.clear();
            picked.set(year, month, date);
            changeDay(picked.getTimeInMillis());
        }, shown.get(Calendar.YEAR), shown.get(Calendar.MONTH), shown.get(Calendar.DAY_OF_MONTH));
        dialog.getDatePicker().setMaxDate(recorderNow());
        dialog.show();
    }

    /** Trên TV: danh sách 30 ngày gần nhất, dễ chọn hơn bảng lịch. */
    private void chooseRecentDay() {
        long today = startOfDay(recorderNow());
        SimpleDateFormat names = new SimpleDateFormat("EEEE dd/MM/yyyy", new Locale("vi", "VN"));
        String[] items = new String[30];
        long[] days = new long[items.length];
        int current = 0;
        for (int i = 0; i < items.length; i++) {
            days[i] = addDays(today, -i);
            String name = names.format(new Date(days[i]));
            items[i] = i == 0 ? "Hôm nay · " + name : i == 1 ? "Hôm qua · " + name : name;
            if (days[i] == day) current = i;
        }
        new AlertDialog.Builder(getContext())
                .setTitle("Chọn ngày")
                .setSingleChoiceItems(items, current, (dialog, which) -> {
                    dialog.dismiss();
                    changeDay(days[which]);
                })
                .setNegativeButton("Huỷ", null)
                .show();
    }

    private void chooseTime() {
        if (!loaded) return;
        if (tv) {
            ClockDialog.show(getContext(), position, (int) Math.min(86399, (recorderNow() - day) / 1000),
                    shownSpans(), second -> jump(second, false));
            return;
        }
        new TimePickerDialog(getContext(), (picker, hour, minute) -> jump(hour * 3600 + minute * 60, false),
                position / 3600, position / 60 % 60, true).show();
    }

    // Thanh thời gian

    @Override
    public void onScrub(int second) {
        timeButton.setText(clockText(second));
    }

    @Override
    public void onPick(int second) {
        timeButton.setText(clockText(second));
        jump(second, false);
    }

    @Override
    public void onZoom() {
        zoomButton.setText(timeline.zoomName());
    }

    @Override
    public void onToggle() {
        togglePause();
    }

    // Hiển thị

    private CameraCell camera(int channel) {
        CameraCell cell = cameras.get(channel);
        if (cell == null) {
            cell = new CameraCell(getContext(), channel, null, true);
            cell.setOnClickListener(v -> zoom(channel));
            cameras.put(channel, cell);
        }
        return cell;
    }

    private void showCameras() {
        List<CameraCell> wanted = new ArrayList<>();
        for (int channel : shownChannels()) wanted.add(camera(channel));
        boolean same = grid.getChildCount() == wanted.size();
        for (int i = 0; same && i < wanted.size(); i++) same = grid.getChildAt(i) == wanted.get(i);
        if (same) return;
        grid.removeAllViews();
        for (CameraCell cell : wanted) grid.addView(cell);
    }

    private void showMessage(String text) {
        message.setText(text);
        message.setVisibility(text.isEmpty() ? GONE : VISIBLE);
    }

    private void setPosition(int second) {
        position = second;
        timeline.setPosition(second);
        if (!timeline.isScrubbing()) timeButton.setText(clockText(second));
    }

    private void refreshTimeline() {
        timeline.show(shownSpans(), (int) Math.min(86399, (recorderNow() - day) / 1000));
    }

    private void updateChannelsButton() {
        String text;
        if (chosen.size() == account.cameras && account.cameras > 1) {
            text = "Tất cả kênh";
        } else if (chosen.size() <= 3) {
            StringBuilder list = new StringBuilder("Kênh ");
            for (int i = 0; i < chosen.size(); i++) list.append(i == 0 ? "" : ", ").append(chosen.get(i));
            text = list.toString();
        } else {
            text = chosen.size() + " kênh";
        }
        channelsButton.setText(text);
    }

    private void updateDateButton() {
        long today = startOfDay(recorderNow());
        dateButton.setText(day == today ? "Hôm nay"
                : day == addDays(today, -1) ? "Hôm qua"
                : new SimpleDateFormat("dd/MM/yyyy", Locale.US).format(new Date(day)));
    }

    // Vòng đời, phím trên remote

    /** App xuống nền: đóng hết phiên phát, kể cả khi đang tạm dừng. */
    void suspend() {
        hidden = true;
        playOnReturn = playing;
        halt();
    }

    void resume() {
        if (!hidden) return;
        hidden = false;
        if (playOnReturn) play(position, false);
        playOnReturn = false;
    }

    void release() {
        if (hider != null) hider.cancel();
        generation++;
        halt();
        worker.shutdownNow();
    }

    /**
     * Thanh nút đè lên hàng ô dưới cùng nên Android không coi nó là "ở phía dưới" (hay các ô là "ở phía trên"):
     * ▼ từ hàng ô cuối xuống thanh thời gian, ▲ từ hàng nút trên cùng lên ô camera.
     */
    private boolean moveFocus(int code) {
        View focused = findFocus();
        if (focused == null) return false;
        if (code == KeyEvent.KEYCODE_DPAD_DOWN && focused instanceof CameraCell
                && !(focused.focusSearch(View.FOCUS_DOWN) instanceof CameraCell)) {
            timeline.requestFocus();
            return true;
        }
        if (code == KeyEvent.KEYCODE_DPAD_UP && focused != timeline && controls.hasFocus()
                && focused.focusSearch(View.FOCUS_UP) == null) {
            View cell = grid.getChildAt(0);
            if (cell != null) cell.requestFocus();
            return true;
        }
        return false;
    }

    /** Thanh nút sắp mờ: đưa con trỏ về thanh thời gian, để OK lúc đó chỉ tạm dừng hoặc phát tiếp. */
    private void parkFocus() {
        View focused = findFocus();
        if (focused != null && focused != timeline && controls.hasFocus()) timeline.requestFocus();
    }

    /** Trả về true nếu đã dùng nút Quay lại (để thôi phóng to). */
    boolean handleBack() {
        if (zoomed == 0) return false;
        zoom(zoomed);
        return true;
    }

    /** Các nút phát, dừng, tua trên remote. */
    boolean handleKey(KeyEvent event) {
        if (hider != null && event.getAction() == KeyEvent.ACTION_DOWN) {
            boolean wasHidden = !hider.isShown();
            hider.poke();
            int code = event.getKeyCode();
            View focused = findFocus();
            // Thanh nút đang mờ: bấm OK lần đầu chỉ để hiện lên, khỏi lỡ tay bấm nhầm nút không nhìn thấy.
            if (wasHidden && (code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER)
                    && focused != null && focused != timeline) {
                return true;
            }
        }
        if (tv && event.getAction() == KeyEvent.ACTION_DOWN && moveFocus(event.getKeyCode())) return true;
        Runnable action;
        switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
                action = this::togglePause;
                break;
            case KeyEvent.KEYCODE_MEDIA_PLAY:
                action = () -> {
                    if (!playing) togglePause();
                };
                break;
            case KeyEvent.KEYCODE_MEDIA_PAUSE:
                action = () -> {
                    if (playing) togglePause();
                };
                break;
            case KeyEvent.KEYCODE_MEDIA_REWIND:
                action = () -> seek(-60);
                break;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD:
                action = () -> seek(60);
                break;
            default:
                return false;
        }
        if (event.getAction() == KeyEvent.ACTION_DOWN) action.run();
        return true;
    }

    // Ngày giờ

    private long recorderNow() {
        return System.currentTimeMillis() + clockOffset;
    }

    private static long startOfDay(long moment) {
        Calendar day = Calendar.getInstance();
        day.setTimeInMillis(moment);
        day.set(Calendar.HOUR_OF_DAY, 0);
        day.set(Calendar.MINUTE, 0);
        day.set(Calendar.SECOND, 0);
        day.set(Calendar.MILLISECOND, 0);
        return day.getTimeInMillis();
    }

    private static long addDays(long day, int count) {
        Calendar calendar = Calendar.getInstance();
        calendar.setTimeInMillis(day);
        calendar.add(Calendar.DAY_OF_MONTH, count);
        return calendar.getTimeInMillis();
    }

    private static String clockText(int second) {
        return String.format(Locale.US, "%02d:%02d:%02d", second / 3600, second / 60 % 60, second % 60);
    }
}
