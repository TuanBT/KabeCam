package io.github.kabecam;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.text.ParseException;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Date;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Hỏi đầu ghi qua web (chuẩn Dahua): giờ hiện tại và những lúc có ghi hình. Gọi ở luồng phụ. */
final class Recordings {

    static final class Reply {
        /** Mã HTTP; 0 là không kết nối được, 401 là sai mật khẩu. */
        final int status;
        final String body;

        Reply(int status, String body) {
            this.status = status;
            this.body = body;
        }
    }

    static final class Search {
        boolean wrongPassword;
        /** Các đoạn {giây bắt đầu, giây kết thúc} trong ngày. null: đầu ghi không trả lời được. */
        List<int[]> spans;
    }

    private static Reply get(Account a, String host, String path) {
        try {
            URL url = new URL("http://" + host + ":" + a.httpPort + "/cgi-bin/" + path);
            HttpURLConnection connection = open(url, null);
            int status = connection.getResponseCode();
            if (status == 401) {
                String challenge = String.valueOf(connection.getHeaderField("WWW-Authenticate"));
                connection.disconnect();
                connection = open(url, digest(challenge, url.getFile(), a.user, a.password));
                status = connection.getResponseCode();
            }
            if (status != 200) return new Reply(status, "");
            try (InputStream in = connection.getInputStream()) {
                ByteArrayOutputStream body = new ByteArrayOutputStream();
                byte[] buffer = new byte[8192];
                int count;
                while (body.size() < 4 << 20 && (count = in.read(buffer)) != -1) body.write(buffer, 0, count);
                return new Reply(status, new String(body.toByteArray(), StandardCharsets.UTF_8));
            }
        } catch (IOException e) {
            return new Reply(0, "");
        }
    }

    private static HttpURLConnection open(URL url, String authorization) throws IOException {
        HttpURLConnection connection = (HttpURLConnection) url.openConnection();
        connection.setConnectTimeout(5000);
        connection.setReadTimeout(10000);
        if (authorization != null) connection.setRequestProperty("Authorization", authorization);
        return connection;
    }

    private static String digest(String challenge, String uri, String user, String password) {
        String realm = parameter(challenge, "realm");
        String nonce = parameter(challenge, "nonce");
        String opaque = parameter(challenge, "opaque");
        String first = Recorder.md5(user + ":" + realm + ":" + password);
        String second = Recorder.md5("GET:" + uri);
        String header = "Digest username=\"" + user + "\", realm=\"" + realm + "\", nonce=\"" + nonce
                + "\", uri=\"" + uri + "\"";
        if (parameter(challenge, "qop").contains("auth")) {
            String random = Long.toHexString(new SecureRandom().nextLong());
            header += ", qop=auth, nc=00000001, cnonce=\"" + random + "\", response=\""
                    + Recorder.md5(first + ":" + nonce + ":00000001:" + random + ":auth:" + second) + "\"";
        } else {
            header += ", response=\"" + Recorder.md5(first + ":" + nonce + ":" + second) + "\"";
        }
        return opaque.isEmpty() ? header : header + ", opaque=\"" + opaque + "\"";
    }

    private static String parameter(String challenge, String name) {
        Matcher m = Pattern.compile("\\b" + name + "=(\"([^\"]*)\"|[^,\\s]+)").matcher(challenge);
        if (!m.find()) return "";
        return m.group(2) != null ? m.group(2) : m.group(1);
    }

    private static SimpleDateFormat format(String pattern) {
        return new SimpleDateFormat(pattern, Locale.US);
    }

    /** Giờ đầu ghi trừ giờ máy này (mili giây), 0 nếu không đọc được. null nếu sai mật khẩu. */
    static Long clockOffset(Account a, String host) {
        long sent = System.currentTimeMillis();
        Reply reply = get(a, host, "global.cgi?action=getCurrentTime");
        long middle = (sent + System.currentTimeMillis()) / 2;
        if (reply.status == 401) return null;
        // Dạng: result=2026-12-10 20:56:10
        String value = reply.body.substring(reply.body.indexOf('=') + 1).trim();
        try {
            Date time = format("yyyy-MM-dd HH:mm:ss").parse(value);
            return time.getTime() - middle;
        } catch (ParseException e) {
            return 0L;
        }
    }

    /** Hỏi cùng lúc mọi kênh xem trong ngày bắt đầu lúc `day` có ghi hình những lúc nào. */
    static Map<Integer, Search> searchAll(Account a, String host, long day) {
        ExecutorService pool = Executors.newFixedThreadPool(Math.min(4, a.cameras));
        Map<Integer, Search> results = new HashMap<>();
        try {
            Map<Integer, Future<Search>> pending = new HashMap<>();
            for (int c = 1; c <= a.cameras; c++) {
                int channel = c;
                pending.put(channel, pool.submit(() -> search(a, host, channel, day)));
            }
            for (Map.Entry<Integer, Future<Search>> entry : pending.entrySet()) {
                results.put(entry.getKey(), entry.getValue().get());
            }
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (ExecutionException e) {
            // kênh nào thiếu thì coi như không hỏi được
        } finally {
            pool.shutdownNow();
        }
        return results;
    }

    private static Search search(Account a, String host, int channel, long day) {
        Search result = new Search();
        Reply created = get(a, host, "mediaFileFind.cgi?action=factory.create");
        result.wrongPassword = created.status == 401;
        if (created.status != 200) return result;
        String id = created.body.substring(created.body.indexOf('=') + 1).trim();
        // Đầu ghi đòi "action" đứng đầu.
        String object = "&object=" + id;
        String date = format("yyyy-MM-dd").format(new Date(day));
        try {
            Reply started = get(a, host, "mediaFileFind.cgi?action=findFile" + object + "&condition.Channel=" + channel
                    + "&condition.StartTime=" + date + "%2000:00:00&condition.EndTime=" + date + "%2023:59:59");
            result.spans = new ArrayList<>();
            // Ngày không có bản ghi nào thì đầu ghi trả lời lỗi.
            if (started.status != 200) return result;
            for (int page = 0; page < 30; page++) { // mỗi lần đầu ghi trả tối đa 100 đoạn
                Reply next = get(a, host, "mediaFileFind.cgi?action=findNextFile" + object + "&count=100");
                if (next.status != 200) break;
                if (addSpans(result.spans, next.body, day) < 100) break;
            }
            result.spans = merge(result.spans);
            return result;
        } finally {
            get(a, host, "mediaFileFind.cgi?action=close" + object);
            get(a, host, "mediaFileFind.cgi?action=destroy" + object);
        }
    }

    /** Đọc các dòng dạng "items[0].StartTime=2026-01-31 07:00:00". Trả về số mục trong trang. */
    private static int addSpans(List<int[]> spans, String body, long day) {
        SimpleDateFormat time = format("yyyy-MM-dd HH:mm:ss");
        Map<String, int[]> items = new HashMap<>();
        for (String line : body.split("\n")) {
            int equals = line.indexOf('=');
            int dot = equals < 0 ? -1 : line.lastIndexOf('.', equals);
            if (dot < 0) continue;
            String field = line.substring(dot + 1, equals);
            if (!field.equals("StartTime") && !field.equals("EndTime")) continue;
            try {
                long moment = time.parse(line.substring(equals + 1).trim()).getTime();
                int second = (int) Math.max(0, Math.min(86400, (moment - day) / 1000));
                String key = line.substring(0, dot);
                int[] item = items.get(key);
                if (item == null) items.put(key, item = new int[]{-1, -1});
                item[field.equals("StartTime") ? 0 : 1] = second;
            } catch (ParseException ignored) {
                // bỏ qua dòng lạ
            }
        }
        for (int[] item : items.values()) {
            if (item[0] >= 0 && item[1] > item[0]) spans.add(item);
        }
        return items.size();
    }

    /** Nối các đoạn chồng lên nhau hoặc sát nhau thành một. */
    static List<int[]> merge(List<int[]> spans) {
        List<int[]> sorted = new ArrayList<>(spans);
        Collections.sort(sorted, (x, y) -> Integer.compare(x[0], y[0]));
        List<int[]> result = new ArrayList<>();
        for (int[] span : sorted) {
            int[] last = result.isEmpty() ? null : result.get(result.size() - 1);
            if (last != null && span[0] <= last[1] + 5) last[1] = Math.max(last[1], span[1]);
            else result.add(span.clone());
        }
        return result;
    }
}
