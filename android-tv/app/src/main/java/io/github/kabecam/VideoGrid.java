package io.github.kabecam;

import android.content.Context;
import android.graphics.Color;
import android.view.View;
import android.view.ViewGroup;

/** Xếp các ô camera sao cho hình to nhất: cầm dọc thì chồng lên nhau, nằm ngang thì chia lưới. */
final class VideoGrid extends ViewGroup {
    VideoGrid(Context context) {
        super(context);
        setBackgroundColor(Color.BLACK);
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        setMeasuredDimension(MeasureSpec.getSize(widthSpec), MeasureSpec.getSize(heightSpec));
    }

    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        int count = getChildCount();
        if (count == 0) return;
        int width = right - left;
        int height = bottom - top;
        int columns = columns(count, width, height);
        int rows = (count + columns - 1) / columns;
        int w = width / columns;
        int h = height / rows;
        // Cầm dọc: ô vừa đúng khung 16:9 và dồn vào giữa, đỡ khoảng đen giữa các camera.
        if (height > width) h = Math.min(h, w * 9 / 16);
        int offset = (height - h * rows) / 2;
        int gap = Ui.dp(getContext(), 1); // khe mỏng để các hình không dính vào nhau
        for (int i = 0; i < count; i++) {
            View cell = getChildAt(i);
            int x = i % columns * w + gap;
            int y = offset + i / columns * h + gap;
            cell.measure(MeasureSpec.makeMeasureSpec(w - 2 * gap, MeasureSpec.EXACTLY),
                    MeasureSpec.makeMeasureSpec(h - 2 * gap, MeasureSpec.EXACTLY));
            cell.layout(x, y, x + w - 2 * gap, y + h - 2 * gap);
        }
    }

    /** Số cột cho hình 16:9 to nhất. Bằng nhau thì màn nằm ngang ưu tiên nhiều cột hơn. */
    private static int columns(int count, int width, int height) {
        int best = 1;
        float bestSize = 0;
        for (int columns = 1; columns <= count; columns++) {
            int rows = (count + columns - 1) / columns;
            float size = Math.min(width / 16f / columns, height / 9f / rows);
            if (size > bestSize * 1.01f || (width > height && size > bestSize * 0.99f)) {
                best = columns;
                bestSize = size;
            }
        }
        return best;
    }
}
