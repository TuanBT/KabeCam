// Xem lại bản ghi: hỏi đầu ghi qua web (chuẩn Dahua), tạo luồng phát lại trong go2rtc,
// và trạm chuyển tiếp để đầu ghi phát nhanh (thêm "Scale: N" vào lệnh PLAY).
package main

import (
	"bufio"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// recorder gọi các trang /cgi-bin/ của đầu ghi, đăng nhập kiểu Digest.
type recorder struct {
	c    config
	host string
}

var challengeField = regexp.MustCompile(`(\w+)=("([^"]*)"|[^,\s]+)`)

func digestHeader(challenge, method, uri, user, password string) string {
	fields := map[string]string{}
	for _, m := range challengeField.FindAllStringSubmatch(challenge, -1) {
		value := m[3]
		if !strings.HasPrefix(m[2], `"`) {
			value = m[2]
		}
		fields[strings.ToLower(m[1])] = value
	}
	ha1 := md5Hex(user + ":" + fields["realm"] + ":" + password)
	ha2 := md5Hex(method + ":" + uri)
	header := fmt.Sprintf(`Digest username="%s", realm="%s", nonce="%s", uri="%s"`, user, fields["realm"], fields["nonce"], uri)
	if strings.Contains(fields["qop"], "auth") {
		random := make([]byte, 8)
		rand.Read(random)
		cnonce := hex.EncodeToString(random)
		response := md5Hex(ha1 + ":" + fields["nonce"] + ":00000001:" + cnonce + ":auth:" + ha2)
		header += fmt.Sprintf(`, qop=auth, nc=00000001, cnonce="%s", response="%s"`, cnonce, response)
	} else {
		header += fmt.Sprintf(`, response="%s"`, md5Hex(ha1+":"+fields["nonce"]+":"+ha2))
	}
	if opaque := fields["opaque"]; opaque != "" {
		header += fmt.Sprintf(`, opaque="%s"`, opaque)
	}
	return header
}

// get trả về mã HTTP và nội dung. path ví dụ "global.cgi?action=getCurrentTime".
func (r recorder) get(path string) (int, string) {
	link := "http://" + net.JoinHostPort(r.host, r.c.httpPort) + "/cgi-bin/" + path
	client := &http.Client{Timeout: 10 * time.Second}
	send := func(auth string) (*http.Response, error) {
		req, err := http.NewRequest("GET", link, nil)
		if err != nil {
			return nil, err
		}
		if auth != "" {
			req.Header.Set("Authorization", auth)
		}
		return client.Do(req)
	}
	res, err := send("")
	if err != nil {
		return 0, ""
	}
	if res.StatusCode == http.StatusUnauthorized {
		challenge := res.Header.Get("WWW-Authenticate")
		uri := res.Request.URL.RequestURI()
		res.Body.Close()
		if res, err = send(digestHeader(challenge, "GET", uri, r.c.user, r.c.password)); err != nil {
			return 0, ""
		}
	}
	defer res.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	return res.StatusCode, string(body)
}

const recorderTime = "2006-01-02 15:04:05"

// clock trả về giờ đầu ghi trừ giờ máy này, tính bằng giây.
func (r recorder) clock() (status int, offset float64, ok bool) {
	sent := time.Now()
	status, body := r.get("global.cgi?action=getCurrentTime")
	received := time.Now()
	// Dạng: result=2026-12-10 20:56:10
	_, value, _ := strings.Cut(strings.TrimSpace(body), "=")
	moment, err := time.ParseInLocation(recorderTime, strings.TrimSpace(value), time.Local)
	if status != http.StatusOK || err != nil {
		return status, 0, false
	}
	middle := sent.Add(received.Sub(sent) / 2)
	return status, moment.Sub(middle).Seconds(), true
}

// Đầu ghi (chuẩn Dahua) ghi múi giờ bằng số thứ tự trong danh sách này: số phút lệch so với GMT.
var recorderZones = []int{0, 60, 120, 180, 210, 240, 270, 300, 330, 345, 360, 390, 420, 480, 540, 570, 600, 660, 720, 780,
	-60, -120, -180, -210, -240, -300, -360, -420, -480, -540, -600, -660, -720}

// fixClock đặt múi giờ và giờ đầu ghi theo máy này rồi bật tự chỉnh giờ qua Internet (NTP).
func (r recorder) fixClock() bool {
	// Đặt múi giờ trước: nếu sai (ví dụ đang để GMT+8), tự chỉnh giờ sẽ làm đồng hồ lệch cả tiếng.
	_, offset := time.Now().Zone()
	zone := slices.Index(recorderZones, offset/60)
	if zone >= 0 {
		status, body := r.get(fmt.Sprintf("configManager.cgi?action=setConfig&NTP.TimeZone=%d", zone))
		if status != http.StatusOK || !strings.Contains(body, "OK") {
			return false
		}
	}
	now := time.Now()
	status, body := r.get("global.cgi?action=setCurrentTime&time=" + now.Format("2006-1-2") + "%20" + now.Format("15:04:05"))
	if status != http.StatusOK || !strings.Contains(body, "OK") {
		return false
	}
	// Đầu ghi không có múi giờ của máy này thì thôi, không bật tự chỉnh.
	if zone < 0 {
		return true
	}
	// Giữ máy chủ giờ đang cài sẵn; chưa có thì dùng pool.ntp.org.
	_, ntp := r.get("configManager.cgi?action=getConfig&name=NTP")
	change := "configManager.cgi?action=setConfig&NTP.Enable=true"
	if !regexp.MustCompile(`NTP\.Address=\S`).MatchString(ntp) {
		change += "&NTP.Address=pool.ntp.org"
	}
	r.get(change)
	return true
}

// search trả về những lúc có ghi hình trong ngày, tính bằng giây kể từ 0 giờ.
// nil, false: đầu ghi không trả lời được. status 401: sai mật khẩu.
func (r recorder) search(channel int, day time.Time) (spans [][2]int, status int, ok bool) {
	status, body := r.get("mediaFileFind.cgi?action=factory.create")
	if status != http.StatusOK {
		return nil, status, false
	}
	_, id, _ := strings.Cut(strings.TrimSpace(body), "=")
	// Đầu ghi đòi "action" đứng đầu.
	find := func(action string) string { return "mediaFileFind.cgi?action=" + action + "&object=" + id }
	defer r.get(find("destroy"))
	defer r.get(find("close"))

	date := day.Format("2006-01-02")
	if status, _ := r.get(find("findFile") + fmt.Sprintf("&condition.Channel=%d&condition.StartTime=%s%%2000:00:00&condition.EndTime=%s%%2023:59:59",
		channel, date, date)); status != http.StatusOK {
		return [][2]int{}, http.StatusOK, true // ngày không có bản ghi nào thì đầu ghi trả lời lỗi
	}
	clamp := func(t time.Time) int { return max(0, min(86400, int(t.Sub(day).Seconds()))) }
	for page := 0; page < 30; page++ { // mỗi lần đầu ghi trả tối đa 100 đoạn
		status, body := r.get(find("findNextFile") + "&count=100")
		if status != http.StatusOK {
			break
		}
		items := map[string]*[2]int{}
		for _, line := range strings.Split(body, "\n") {
			// Dạng: items[0].StartTime=2026-01-31 07:00:00
			key, value, found := strings.Cut(strings.TrimSpace(line), "=")
			dot := strings.LastIndex(key, ".")
			if !found || dot < 0 {
				continue
			}
			moment, err := time.ParseInLocation(recorderTime, value, time.Local)
			if err != nil {
				continue
			}
			item := items[key[:dot]]
			if item == nil {
				item = &[2]int{-1, -1}
				items[key[:dot]] = item
			}
			switch key[dot+1:] {
			case "StartTime":
				item[0] = clamp(moment)
			case "EndTime":
				item[1] = clamp(moment)
			}
		}
		for _, item := range items {
			if item[0] >= 0 && item[1] > item[0] {
				spans = append(spans, *item)
			}
		}
		if len(items) < 100 {
			break
		}
	}
	return merge(spans), http.StatusOK, true
}

// merge nối các đoạn chồng lên nhau hoặc sát nhau.
func merge(spans [][2]int) [][2]int {
	sort.Slice(spans, func(i, j int) bool { return spans[i][0] < spans[j][0] })
	result := [][2]int{}
	for _, s := range spans {
		if n := len(result); n > 0 && s[0] <= result[n-1][1]+5 {
			result[n-1][1] = max(result[n-1][1], s[1])
		} else {
			result = append(result, s)
		}
	}
	return result
}

// relay là trạm chuyển tiếp RTSP giữa go2rtc và đầu ghi. Khi tua, nó thêm "Scale: N" vào lệnh PLAY
// để đầu ghi phát nhanh. Đóng relay là cắt hẳn phiên phát lại trên đầu ghi, kể cả khi go2rtc
// còn giữ luồng (đầu ghi chỉ cho mở một số phiên cùng lúc).
//
// Relay cũng đọc mốc thời gian RTP của từng hình để trang biết đang xem tới giây nào của bản ghi.
//
// Khi tua, đầu ghi chỉ gửi hình chính, mỗi hình cách nhau vài giây theo mốc gốc. go2rtc thay
// những khoảng dài hơn 1 giây bằng một độ dài rất nhỏ, và trình duyệt bị khựng. Nên relay ghi lại
// mốc của mỗi hình theo lúc nó tới (cách nhau tối đa 0,9 giây): với go2rtc và trình duyệt, luồng
// tua giống một camera trực tiếp ít hình mỗi giây.
type relay struct {
	listener net.Listener
	retime   bool
	mu       sync.Mutex
	conns    []net.Conn
	closed   bool
	started  bool
	first    uint32    // mốc RTP gốc của hình đầu tiên
	media    int64     // xa nhất đã nhận, tính từ hình đầu tiên (90000 mỗi giây)
	arrived  time.Time // lúc hình đang nhận bắt đầu tới
	frame    uint32    // mốc gốc của hình đang nhận
	stamp    int64     // mốc mới của hình đó, tính từ hình đầu tiên
}

// packet ghi nhận (và khi tua thì sửa mốc) một gói RTP đầu ghi gửi về. Kênh chẵn là RTP, kênh lẻ là RTCP.
func (r *relay) packet(channel byte, data []byte) {
	if channel%2 != 0 || len(data) < 12 || data[0]>>6 != 2 {
		return
	}
	ts := binary.BigEndian.Uint32(data[4:8])
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.started {
		r.started, r.first, r.media = true, ts, 0
		r.arrived, r.frame, r.stamp = time.Now(), ts, 0
	}
	if d := int64(int32(ts - r.first)); d > r.media {
		r.media = d
	}
	if !r.retime {
		return
	}
	if ts != r.frame {
		// Hình mới: cách hình trước đúng bằng thời gian chờ nó, trong khoảng 1/30 đến 0,9 giây.
		now := time.Now()
		r.stamp += max(3000, min(int64(now.Sub(r.arrived).Seconds()*90000), 81000))
		r.frame, r.arrived = ts, now
	}
	binary.BigEndian.PutUint32(data[4:8], r.first+uint32(r.stamp))
}

// position: số giây bản ghi đã nhận được; -1 khi chưa có hình nào.
func (r *relay) position() float64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.started {
		return -1
	}
	return float64(r.media) / 90000
}

func startRelay(target string, speed int) (*relay, error) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	r := &relay{listener: listener, retime: speed > 1}
	header := ""
	if speed > 1 {
		header = fmt.Sprintf("Scale: %d.0\r\n", speed)
	}
	go func() {
		for {
			client, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer client.Close()
				if !r.track(client) {
					return
				}
				server, err := net.DialTimeout("tcp", target, 5*time.Second)
				if err != nil {
					return
				}
				defer server.Close()
				if !r.track(server) {
					return
				}
				// go2rtc kết nối lại thì đầu ghi phát lại từ đầu.
				r.mu.Lock()
				r.started = false
				r.mu.Unlock()
				go func() {
					forward(server, client, "", r.packet)
					client.Close()
					server.Close()
				}()
				forward(client, server, header, nil)
			}()
		}
	}()
	return r, nil
}

func (r *relay) track(conn net.Conn) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.closed {
		conn.Close()
		return false
	}
	r.conns = append(r.conns, conn)
	return true
}

func (r *relay) Close() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.closed = true
	r.listener.Close()
	for _, conn := range r.conns {
		conn.Close()
	}
}

// forward chuyển tin RTSP từ source sang target. Gói nhị phân ("$...") chuyển nguyên và báo cho onPacket.
// header (nếu có) được thêm vào lệnh PLAY.
func forward(source io.Reader, target io.Writer, header string, onPacket func(channel byte, data []byte)) {
	r := bufio.NewReader(source)
	for {
		first, err := r.Peek(1)
		if err != nil {
			return
		}
		if first[0] == '$' {
			head := make([]byte, 4)
			if _, err := io.ReadFull(r, head); err != nil {
				return
			}
			body := make([]byte, int(head[2])<<8|int(head[3]))
			if _, err := io.ReadFull(r, body); err != nil {
				return
			}
			if onPacket != nil {
				onPacket(head[1], body)
			}
			if _, err := target.Write(append(head, body...)); err != nil {
				return
			}
			continue
		}
		var message strings.Builder
		length := 0
		for {
			line, err := r.ReadString('\n')
			if err != nil {
				return
			}
			if strings.TrimRight(line, "\r\n") == "" {
				break
			}
			message.WriteString(line)
			if key, value, ok := strings.Cut(line, ":"); ok && strings.EqualFold(strings.TrimSpace(key), "Content-Length") {
				length, _ = strconv.Atoi(strings.TrimSpace(value))
			}
		}
		if header != "" && strings.HasPrefix(message.String(), "PLAY ") {
			message.WriteString(header)
		}
		message.WriteString("\r\n")
		body := make([]byte, length)
		if _, err := io.ReadFull(r, body); err != nil {
			return
		}
		if _, err := io.WriteString(target, message.String()); err != nil {
			return
		}
		if _, err := target.Write(body); err != nil {
			return
		}
	}
}

// playback giữ các luồng xem lại đang mở trong go2rtc.
type playback struct {
	rec    recorder
	api    string
	mu     sync.Mutex
	count  int
	relays map[string]*relay
}

func (p *playback) addStream(name, source string) error {
	query := url.Values{"name": {name}, "src": {source}}
	req, _ := http.NewRequest("PUT", "http://"+p.api+"/api/streams?"+query.Encode(), nil)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("go2rtc trả lời %d", res.StatusCode)
	}
	return nil
}

func (p *playback) removeStream(name string) {
	req, _ := http.NewRequest("DELETE", "http://"+p.api+"/api/streams?"+url.Values{"src": {name}}.Encode(), nil)
	if res, err := http.DefaultClient.Do(req); err == nil {
		res.Body.Close()
	}
	p.mu.Lock()
	relay := p.relays[name]
	delete(p.relays, name)
	p.mu.Unlock()
	if relay != nil {
		relay.Close()
	}
}

// open tạo một luồng phát lại cho go2rtc và trả về tên luồng.
func (p *playback) open(channel int, start, end time.Time, speed int) (string, error) {
	c := p.rec.c
	relay, err := startRelay(net.JoinHostPort(p.rec.host, c.port), speed)
	if err != nil {
		return "", err
	}
	const layout = "2006_01_02_15_04_05"
	source := url.URL{
		Scheme:   "rtsp",
		User:     url.UserPassword(c.user, c.password),
		Host:     relay.listener.Addr().String(),
		Path:     "/cam/playback",
		RawQuery: fmt.Sprintf("channel=%d&starttime=%s&endtime=%s", channel, start.Format(layout), end.Format(layout)),
		Fragment: "media=video",
	}
	p.mu.Lock()
	p.count++
	name := fmt.Sprintf("playback%d", p.count)
	p.relays[name] = relay
	p.mu.Unlock()
	if err := p.addStream(name, source.String()); err != nil {
		p.removeStream(name)
		return "", err
	}
	return name, nil
}

// guard: lệnh làm thay đổi phải có dòng X-KabeCam, trang web khác trên máy không gửi được dòng này.
func guard(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.Header.Get("X-KabeCam") != "1" {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		next(w, r)
	}
}

// routes thêm các đường /api/... mà trang xem lại cần. Mật khẩu không bao giờ gửi về trang.
func (p *playback) routes(mux *http.ServeMux) {
	reply := func(w http.ResponseWriter, value any) {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(value)
	}
	channelOf := func(r *http.Request) (int, bool) {
		n, err := strconv.Atoi(r.URL.Query().Get("channel"))
		for _, ch := range p.rec.c.channels {
			if err == nil && ch == n {
				return n, true
			}
		}
		return 0, false
	}

	mux.HandleFunc("/api/clock", func(w http.ResponseWriter, r *http.Request) {
		status, offset, ok := p.rec.clock()
		reply(w, map[string]any{"ok": ok, "offset": offset, "wrongPassword": status == http.StatusUnauthorized})
	})
	mux.HandleFunc("/api/clock/fix", guard(func(w http.ResponseWriter, r *http.Request) {
		fixed := p.rec.fixClock()
		_, offset, ok := p.rec.clock()
		reply(w, map[string]any{"ok": fixed && ok, "offset": offset})
	}))
	mux.HandleFunc("/api/recordings", func(w http.ResponseWriter, r *http.Request) {
		day, err := time.ParseInLocation("2006-01-02", r.URL.Query().Get("date"), time.Local)
		if err != nil {
			http.Error(w, "bad date", http.StatusBadRequest)
			return
		}
		var mu sync.Mutex
		var wg sync.WaitGroup
		// null: đầu ghi không trả lời được cho kênh đó.
		channels := map[string]any{}
		wrongPassword := false
		for _, ch := range p.rec.c.channels {
			wg.Add(1)
			go func() {
				defer wg.Done()
				spans, status, ok := p.rec.search(ch, day)
				mu.Lock()
				defer mu.Unlock()
				wrongPassword = wrongPassword || status == http.StatusUnauthorized
				if ok {
					channels[strconv.Itoa(ch)] = spans
				} else {
					channels[strconv.Itoa(ch)] = nil
				}
			}()
		}
		wg.Wait()
		reply(w, map[string]any{"channels": channels, "wrongPassword": wrongPassword})
	})
	mux.HandleFunc("/api/playback/open", guard(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		channel, ok := channelOf(r)
		start, err1 := time.ParseInLocation(recorderTime, q.Get("start"), time.Local)
		end, err2 := time.ParseInLocation(recorderTime, q.Get("end"), time.Local)
		speed, _ := strconv.Atoi(q.Get("speed"))
		if !ok || err1 != nil || err2 != nil || !end.After(start) || (speed != 1 && speed != 2 && speed != 4 && speed != 8) {
			http.Error(w, "bad request", http.StatusBadRequest)
			return
		}
		name, err := p.open(channel, start, end, speed)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		reply(w, map[string]any{"stream": name})
	}))
	// Đang xem tới giây thứ mấy của từng luồng, tính từ lúc bắt đầu phát luồng đó.
	mux.HandleFunc("/api/playback/position", func(w http.ResponseWriter, r *http.Request) {
		result := map[string]float64{}
		p.mu.Lock()
		for _, name := range r.URL.Query()["stream"] {
			if relay := p.relays[name]; relay != nil {
				result[name] = relay.position()
			}
		}
		p.mu.Unlock()
		reply(w, result)
	})
	mux.HandleFunc("/api/playback/close", guard(func(w http.ResponseWriter, r *http.Request) {
		if name := r.URL.Query().Get("stream"); strings.HasPrefix(name, "playback") {
			p.removeStream(name)
		}
		reply(w, map[string]any{"ok": true})
	}))
}
