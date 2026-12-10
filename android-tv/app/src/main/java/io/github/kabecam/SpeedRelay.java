package io.github.kabecam;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Trạm chuyển tiếp trên chính máy, dùng khi tua nhanh.
 *
 * Trình phát không gửi được dòng "Scale" để đầu ghi phát nhanh, nên trạm thêm "Scale: N" vào lệnh PLAY.
 * Khi tua, đầu ghi chỉ gửi hình chính, cách nhau vài giây theo mốc gốc. Trạm ghi lại mốc của mỗi hình
 * theo lúc nó tới (cách nhau tối đa 0,9 giây) để trình phát chạy mượt, và nhớ mốc gốc xa nhất
 * để biết đang xem tới đâu.
 */
final class SpeedRelay {
    private static final Pattern LENGTH = Pattern.compile("(?i)content-length:\\s*(\\d+)");

    final int port;
    private final ServerSocket listener;
    private final List<Socket> sockets = new ArrayList<>();
    private boolean closed;
    private boolean started;
    private int first;      // mốc RTP gốc của hình đầu tiên
    private int frame;      // mốc gốc của hình đang nhận
    private long media;     // xa nhất đã nhận, tính từ hình đầu tiên (90000 mỗi giây)
    private long stamp;     // mốc mới của hình đang nhận, tính từ hình đầu tiên
    private long arrived;   // lúc hình đang nhận bắt đầu tới (nano giây)

    SpeedRelay(String host, int target, int speed) throws IOException {
        listener = new ServerSocket(0, 4, InetAddress.getByAddress(new byte[]{127, 0, 0, 1}));
        port = listener.getLocalPort();
        String scale = "Scale: " + speed + ".0\r\n";
        new Thread(() -> {
            try {
                while (true) {
                    Socket player = listener.accept();
                    new Thread(() -> connect(player, host, target, scale)).start();
                }
            } catch (IOException e) {
                // trạm đã đóng
            }
        }).start();
    }

    /** Số giây bản ghi đã nhận được; 0 khi chưa có hình nào. */
    synchronized double seconds() {
        return started ? media / 90000.0 : 0;
    }

    /** Đóng trạm là cắt hẳn phiên phát lại trên đầu ghi. */
    synchronized void close() {
        closed = true;
        try {
            listener.close();
            for (Socket socket : sockets) socket.close();
        } catch (IOException ignored) {
            // đóng rồi thì thôi
        }
    }

    private synchronized boolean track(Socket socket) {
        if (!closed) sockets.add(socket);
        return !closed;
    }

    private void connect(Socket player, String host, int target, String scale) {
        try (Socket client = player; Socket recorder = new Socket()) {
            if (!track(client) || !track(recorder)) return;
            recorder.connect(new InetSocketAddress(host, target), 5000);
            synchronized (this) {
                started = false;
            }
            Thread back = new Thread(() -> {
                try {
                    forward(recorder, client, null);
                } catch (IOException ignored) {
                    // một đầu đã ngắt
                } finally {
                    shut(client, recorder);
                }
            });
            back.start();
            try {
                forward(client, recorder, scale);
            } finally {
                shut(client, recorder);
            }
        } catch (IOException ignored) {
            // một đầu đã ngắt
        }
    }

    private static void shut(Socket a, Socket b) {
        try {
            a.close();
            b.close();
        } catch (IOException ignored) {
            // đóng rồi thì thôi
        }
    }

    /**
     * Chuyển tin RTSP từ `from` sang `to`. `scale` khác null là chiều từ trình phát: thêm vào lệnh PLAY.
     * `scale` null là chiều từ đầu ghi: sửa mốc thời gian của gói hình.
     */
    private void forward(Socket from, Socket to, String scale) throws IOException {
        DataInputStream in = new DataInputStream(new BufferedInputStream(from.getInputStream(), 65536));
        OutputStream out = to.getOutputStream();
        int start;
        while ((start = in.read()) != -1) {
            if (start == '$') { // gói nhị phân: "$", số kênh, độ dài, dữ liệu
                int channel = in.readUnsignedByte();
                int length = in.readUnsignedShort();
                byte[] packet = new byte[4 + length];
                packet[0] = '$';
                packet[1] = (byte) channel;
                packet[2] = (byte) (length >> 8);
                packet[3] = (byte) length;
                in.readFully(packet, 4, length);
                // Kênh chẵn là hình (RTP), kênh lẻ là báo cáo (RTCP).
                if (scale == null && channel % 2 == 0) retime(packet);
                out.write(packet);
            } else {
                ByteArrayOutputStream head = new ByteArrayOutputStream();
                head.write(start);
                int ending = 0; // đã khớp mấy ký tự của "\r\n\r\n"
                while (ending < 4) {
                    int c = in.readUnsignedByte();
                    head.write(c);
                    if (c == (ending % 2 == 0 ? '\r' : '\n')) ending++;
                    else ending = c == '\r' ? 1 : 0;
                }
                String text = new String(head.toByteArray(), StandardCharsets.ISO_8859_1);
                Matcher length = LENGTH.matcher(text);
                byte[] body = new byte[length.find() ? Integer.parseInt(length.group(1)) : 0];
                in.readFully(body);
                if (scale != null && text.startsWith("PLAY ")) {
                    text = text.substring(0, text.length() - 2) + scale + "\r\n";
                }
                out.write(text.getBytes(StandardCharsets.ISO_8859_1));
                out.write(body);
            }
            out.flush();
        }
    }

    private synchronized void retime(byte[] packet) {
        if (packet.length < 16 || (packet[4] & 0xC0) != 0x80) return;
        ByteBuffer rtp = ByteBuffer.wrap(packet);
        int time = rtp.getInt(8);
        long now = System.nanoTime();
        if (!started) {
            started = true;
            first = frame = time;
            media = stamp = 0;
            arrived = now;
        }
        media = Math.max(media, time - first);
        if (time != frame) {
            // Hình mới: cách hình trước đúng bằng thời gian chờ nó, trong khoảng 1/30 đến 0,9 giây.
            long waited = (now - arrived) * 9 / 100000;
            stamp += Math.max(3000, Math.min(waited, 81000));
            frame = time;
            arrived = now;
        }
        rtp.putInt(8, first + (int) stamp);
    }
}
