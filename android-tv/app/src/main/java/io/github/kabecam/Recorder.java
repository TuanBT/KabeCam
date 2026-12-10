package io.github.kabecam;

import android.net.Uri;

import java.io.IOException;
import java.io.InputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.net.SocketException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.text.SimpleDateFormat;
import java.util.Collections;
import java.util.Date;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorCompletionService;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Làm việc với đầu ghi KBVision (cùng chuẩn Dahua) qua RTSP. */
final class Recorder {

    static String url(Account a, String host, int channel, boolean hd) {
        return "rtsp://" + Uri.encode(a.user) + ":" + Uri.encode(a.password) + "@" + host + ":" + a.port
                + path(channel, hd);
    }

    /** Đường dẫn phát lại bản ghi từ lúc `from` tới `to` (giờ của đầu ghi). */
    static String playbackUrl(Account a, String host, int port, int channel, long from, long to) {
        SimpleDateFormat time = new SimpleDateFormat("yyyy_MM_dd_HH_mm_ss", Locale.US);
        return "rtsp://" + Uri.encode(a.user) + ":" + Uri.encode(a.password) + "@" + host + ":" + port
                + "/cam/playback?channel=" + channel
                + "&starttime=" + time.format(new Date(from)) + "&endtime=" + time.format(new Date(to));
    }

    private static String path(int channel, boolean hd) {
        return "/cam/realmonitor?channel=" + channel + "&subtype=" + (hd ? 0 : 1);
    }

    /** Quét mạng nội bộ. Thiết bị trả lời kèm realm="Login to <SN>". Trả về null nếu không thấy. */
    static String findHost(String serial, int port) {
        Set<String> networks = new LinkedHashSet<>();
        try {
            for (NetworkInterface card : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                for (InetAddress address : Collections.list(card.getInetAddresses())) {
                    if (address instanceof Inet4Address && address.isSiteLocalAddress()) {
                        String ip = address.getHostAddress();
                        networks.add(ip.substring(0, ip.lastIndexOf('.')));
                    }
                }
            }
        } catch (SocketException ignored) {
            // vẫn quét các mạng phổ biến bên dưới
        }
        // Lớp modem nhà mạng, phòng khi TV nằm sau một router khác.
        networks.add("192.168.1");
        networks.add("192.168.0");

        ExecutorService pool = Executors.newFixedThreadPool(48);
        ExecutorCompletionService<String> results = new ExecutorCompletionService<>(pool);
        int count = 0;
        for (String network : networks) {
            for (int i = 1; i < 255; i++) {
                String host = network + "." + i;
                results.submit(() -> hasSerial(host, port, serial) ? host : null);
                count++;
            }
        }
        try {
            for (int i = 0; i < count; i++) {
                String host = results.take().get();
                if (host != null) return host;
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException ignored) {
            // coi như không tìm thấy
        } finally {
            pool.shutdownNow();
        }
        return null;
    }

    private static boolean hasSerial(String host, int port, String serial) {
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(host, port), 1000);
            socket.setSoTimeout(3000);
            String reply = describe(socket, 1, "rtsp://" + host + ":" + port + path(1, false), "");
            return reply.toUpperCase(Locale.US).contains("LOGIN TO " + serial + "\"");
        } catch (IOException e) {
            return false;
        }
    }

    /**
     * Thử đăng nhập đúng một lần, để mật khẩu sai không làm đầu ghi khoá tài khoản.
     * Trả về null nếu được, ngược lại là câu báo lỗi.
     */
    static String checkLogin(String host, int port, String user, String password) {
        String uri = "rtsp://" + host + ":" + port + path(1, false);
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(host, port), 5000);
            socket.setSoTimeout(5000);
            String reply = describe(socket, 1, uri, "");
            if (reply.isEmpty()) return "Đầu ghi không trả lời";
            String realm = field(reply, "realm");
            String nonce = field(reply, "nonce");
            if (realm == null || nonce == null) return null; // không dùng Digest
            String response = md5(md5(user + ":" + realm + ":" + password) + ":" + nonce + ":" + md5("DESCRIBE:" + uri));
            String authorization = "Authorization: Digest username=\"" + user + "\", realm=\"" + realm
                    + "\", nonce=\"" + nonce + "\", uri=\"" + uri + "\", response=\"" + response + "\"\r\n";
            String status = describe(socket, 2, uri, authorization).split("\r\n", 2)[0];
            if (status.contains("401") || status.contains("403")) {
                return "Sai tên đăng nhập hoặc mật khẩu (hoặc tài khoản đang bị khoá)";
            }
            return null;
        } catch (IOException e) {
            return "Không kết nối được tới đầu ghi";
        }
    }

    /** Gửi DESCRIBE và đọc phần đầu câu trả lời (tới dòng trống). */
    private static String describe(Socket socket, int seq, String uri, String extra) throws IOException {
        String request = "DESCRIBE " + uri + " RTSP/1.0\r\nCSeq: " + seq + "\r\n" + extra + "\r\n";
        socket.getOutputStream().write(request.getBytes(StandardCharsets.UTF_8));
        InputStream in = socket.getInputStream();
        StringBuilder reply = new StringBuilder();
        int c;
        while (reply.length() < 8192 && (c = in.read()) != -1) {
            reply.append((char) c);
            if (c == '\n' && reply.toString().endsWith("\r\n\r\n")) break;
        }
        return reply.toString();
    }

    private static String field(String reply, String name) {
        Matcher m = Pattern.compile(name + "=\"([^\"]*)\"").matcher(reply);
        return m.find() ? m.group(1) : null;
    }

    static String md5(String text) {
        try {
            StringBuilder hex = new StringBuilder();
            for (byte b : MessageDigest.getInstance("MD5").digest(text.getBytes(StandardCharsets.UTF_8))) {
                hex.append(String.format(Locale.US, "%02x", b & 0xff));
            }
            return hex.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }
}
