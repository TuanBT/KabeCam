// KabeCam cho Windows: đọc .env cạnh file .exe, tìm đầu ghi theo SN,
// chạy go2rtc và mở trình duyệt xem camera dạng lưới.
package main

import (
	"bufio"
	"crypto/md5"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

//go:embed page.html
var pageHTML []byte

//go:embed icon.png
var iconPNG []byte

type config struct {
	name, serial, host, port, httpPort, user, password, subtype, aspect string
	channels                                                            []int
}

func loadConfig(path string) (config, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return config{}, errors.New("không đọc được file .env cạnh chương trình")
	}
	env := map[string]string{}
	// Notepad có thể thêm BOM ở đầu file.
	for _, line := range strings.Split(strings.TrimPrefix(string(data), "\uFEFF"), "\n") {
		line = strings.TrimSpace(line)
		key, value, ok := strings.Cut(line, "=")
		if !ok || strings.HasPrefix(line, "#") {
			continue
		}
		value = strings.TrimSpace(value)
		if len(value) >= 2 && (value[0] == '"' || value[0] == '\'') && value[len(value)-1] == value[0] {
			value = value[1 : len(value)-1]
		}
		env[strings.TrimSpace(key)] = value
	}
	or := func(key, fallback string) string {
		if env[key] == "" {
			return fallback
		}
		return env[key]
	}
	c := config{
		name:     or("NAME", "KabeCam"),
		serial:   strings.ToUpper(env["SN"]),
		host:     env["CAMERA_HOST"],
		port:     or("CAMERA_PORT", "554"),
		httpPort: or("CAMERA_HTTP_PORT", "80"),
		user:     or("CAMERA_USER", "admin"),
		password: env["CAMERA_PASSWORD"],
		subtype:  or("CAMERA_SUBTYPE", "1"),
		aspect:   or("ASPECT", "auto"),
	}
	for _, s := range strings.Split(env["CAMERA_CHANNELS"], ",") {
		if n, err := strconv.Atoi(strings.TrimSpace(s)); err == nil {
			c.channels = append(c.channels, n)
		}
	}
	if len(c.channels) == 0 {
		c.channels = []int{1, 2, 3, 4}
	}
	if c.password == "" || (c.serial == "" && c.host == "") {
		return c, errors.New("file .env thiếu SN hoặc mật khẩu")
	}
	return c, nil
}

// Đường dẫn RTSP của KBVision (cùng chuẩn Dahua).
func rtspURL(addr string, channel int, subtype string) string {
	return fmt.Sprintf("rtsp://%s/cam/realmonitor?channel=%d&subtype=%s", addr, channel, subtype)
}

// describe gửi một yêu cầu RTSP DESCRIBE và trả về phần đầu của câu trả lời.
func describe(conn net.Conn, r *bufio.Reader, seq int, uri, extra string) string {
	conn.SetDeadline(time.Now().Add(3 * time.Second))
	fmt.Fprintf(conn, "DESCRIBE %s RTSP/1.0\r\nCSeq: %d\r\n%s\r\n", uri, seq, extra)
	var reply strings.Builder
	for {
		line, err := r.ReadString('\n')
		if err != nil || line == "\r\n" {
			return reply.String()
		}
		reply.WriteString(line)
	}
}

// findHost quét mạng nội bộ. Thiết bị KBVision trả lời kèm realm="Login to <SN>".
func findHost(serial, port string) string {
	var networks []string
	seen := map[string]bool{}
	add := func(n string) {
		if !seen[n] {
			seen[n] = true
			networks = append(networks, n)
		}
	}
	addresses, _ := net.InterfaceAddrs()
	for _, a := range addresses {
		if n, ok := a.(*net.IPNet); ok {
			if ip := n.IP.To4(); ip != nil && ip.IsPrivate() {
				add(fmt.Sprintf("%d.%d.%d", ip[0], ip[1], ip[2]))
			}
		}
	}
	// Lớp modem nhà mạng, phòng khi máy này nằm sau một router khác.
	add("192.168.1")
	add("192.168.0")

	found := make(chan string, 1)
	go func() {
		var wg sync.WaitGroup
		limit := make(chan struct{}, 64)
		for _, network := range networks {
			for i := 1; i < 255; i++ {
				host := fmt.Sprintf("%s.%d", network, i)
				wg.Add(1)
				limit <- struct{}{}
				go func() {
					defer wg.Done()
					defer func() { <-limit }()
					addr := net.JoinHostPort(host, port)
					conn, err := net.DialTimeout("tcp", addr, time.Second)
					if err != nil {
						return
					}
					defer conn.Close()
					reply := describe(conn, bufio.NewReader(conn), 1, rtspURL(addr, 1, "1"), "")
					if strings.Contains(strings.ToUpper(reply), "LOGIN TO "+serial+`"`) {
						select {
						case found <- host:
						default:
						}
					}
				}()
			}
		}
		wg.Wait()
		close(found)
	}()
	return <-found // rỗng nếu quét hết mà không thấy
}

func md5Hex(s string) string { return fmt.Sprintf("%x", md5.Sum([]byte(s))) }

// checkLogin thử đăng nhập đúng một lần. Nếu mật khẩu sai mà cứ để trình duyệt
// kết nối lại liên tục, đầu ghi sẽ khoá tài khoản.
func checkLogin(c config, host string) error {
	addr := net.JoinHostPort(host, c.port)
	conn, err := net.DialTimeout("tcp", addr, 5*time.Second)
	if err != nil {
		return fmt.Errorf("không kết nối được tới %s", addr)
	}
	defer conn.Close()
	r := bufio.NewReader(conn)
	uri := rtspURL(addr, c.channels[0], c.subtype)

	reply := describe(conn, r, 1, uri, "")
	if reply == "" {
		return fmt.Errorf("%s không trả lời", addr)
	}
	field := func(name string) string {
		m := regexp.MustCompile(name + `="([^"]*)"`).FindStringSubmatch(reply)
		if m == nil {
			return ""
		}
		return m[1]
	}
	realm, nonce := field("realm"), field("nonce")
	if nonce == "" {
		return nil // thiết bị không dùng Digest, để go2rtc tự đăng nhập
	}
	response := md5Hex(md5Hex(c.user+":"+realm+":"+c.password) + ":" + nonce + ":" + md5Hex("DESCRIBE:"+uri))
	auth := fmt.Sprintf("Authorization: Digest username=\"%s\", realm=\"%s\", nonce=\"%s\", uri=\"%s\", response=\"%s\"\r\n",
		c.user, realm, nonce, uri, response)
	status, _, _ := strings.Cut(describe(conn, r, 2, uri, auth), "\r\n")
	if strings.Contains(status, "401") || strings.Contains(status, "403") {
		return errors.New("sai tên đăng nhập hoặc mật khẩu (hoặc tài khoản đang bị khoá)")
	}
	return nil
}

func freeAddr() (string, error) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return "", err
	}
	defer l.Close()
	return l.Addr().String(), nil
}

// startPlayer chạy go2rtc, chỉ nghe trên chính máy này.
func startPlayer(dir, api string, c config, host string) (*exec.Cmd, error) {
	streams := map[string]string{}
	source := func(channel int, subtype string) string {
		u := url.URL{
			Scheme:   "rtsp",
			User:     url.UserPassword(c.user, c.password),
			Host:     net.JoinHostPort(host, c.port),
			Path:     "/cam/realmonitor",
			RawQuery: fmt.Sprintf("channel=%d&subtype=%s", channel, subtype),
			Fragment: "media=video",
		}
		return u.String()
	}
	for _, ch := range c.channels {
		streams[fmt.Sprintf("cam%d", ch)] = source(ch, c.subtype)
		// Dùng khi phóng to; go2rtc chỉ kết nối khi có người xem.
		streams[fmt.Sprintf("cam%dhd", ch)] = source(ch, "0")
	}
	settings, err := json.Marshal(map[string]any{
		"api":     map[string]string{"listen": api},
		"rtsp":    map[string]string{"listen": ""},
		"webrtc":  map[string]string{"listen": ""},
		"streams": streams,
	})
	if err != nil {
		return nil, err
	}
	file, err := os.CreateTemp("", "kabecam-*.yaml")
	if err != nil {
		return nil, err
	}
	// File tạm có mật khẩu: xoá ngay khi go2rtc đã đọc xong.
	defer os.Remove(file.Name())
	_, err = file.Write(settings)
	file.Close()
	if err != nil {
		return nil, err
	}

	binary := "go2rtc"
	if runtime.GOOS == "windows" {
		binary = "go2rtc.exe"
	}
	cmd := exec.Command(filepath.Join(dir, binary), "-config", file.Name())
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("không chạy được %s: %w", binary, err)
	}
	for i := 0; i < 50; i++ {
		if conn, err := net.Dial("tcp", api); err == nil {
			conn.Close()
			return cmd, nil
		}
		time.Sleep(200 * time.Millisecond)
	}
	cmd.Process.Kill()
	return nil, errors.New("go2rtc không khởi động được")
}

// viewerPage phục vụ trang xem camera. Chỉ chuyển tiếp đúng những gì trang cần
// từ go2rtc, phần còn lại (có mật khẩu) không đi qua đây.
func viewerPage(api string, c config, host string) http.Handler {
	settings, _ := json.Marshal(map[string]any{"name": c.name, "channels": c.channels, "aspect": c.aspect})
	player := httputil.NewSingleHostReverseProxy(&url.URL{Scheme: "http", Host: api})
	send := func(contentType string, body []byte) http.HandlerFunc {
		return func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Content-Type", contentType)
			w.Write(body)
		}
	}
	mux := http.NewServeMux()
	for _, path := range []string{"/video-stream.js", "/video-rtc.js", "/api/ws"} {
		mux.Handle(path, player)
	}
	mux.Handle("/config.json", send("application/json", settings))
	pb := &playback{rec: recorder{c: c, host: host}, api: api, relays: map[string]*relay{}}
	pb.routes(mux)
	mux.Handle("/api/pin", guard(pinRoute))
	mux.Handle("/icon.png", send("image/png", iconPNG))
	mux.Handle("/", send("text/html; charset=utf-8", pageHTML))
	return mux
}

func openBrowser(link string) {
	if runtime.GOOS != "windows" {
		return
	}
	// Ưu tiên Edge ở chế độ cửa sổ riêng, không có thanh địa chỉ.
	for _, base := range []string{os.Getenv("ProgramFiles(x86)"), os.Getenv("ProgramFiles")} {
		edge := filepath.Join(base, "Microsoft", "Edge", "Application", "msedge.exe")
		if _, err := os.Stat(edge); err == nil && exec.Command(edge, "--app="+link, "--start-maximized").Start() == nil {
			return
		}
	}
	exec.Command("rundll32", "url.dll,FileProtocolHandler", link).Start()
}

func run() error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	dir := filepath.Dir(exe)
	c, err := loadConfig(filepath.Join(dir, ".env"))
	if err != nil {
		return err
	}

	host := c.host
	if host == "" {
		fmt.Println("Đang tìm đầu ghi theo SN...")
		if host = findHost(c.serial, c.port); host == "" {
			return errors.New("không tìm thấy đầu ghi. Máy này phải cùng mạng nội bộ với đầu ghi")
		}
	}
	fmt.Println("Đầu ghi:", host)
	if err := checkLogin(c, host); err != nil {
		return err
	}

	api, err := freeAddr()
	if err != nil {
		return err
	}
	player, err := startPlayer(dir, api, c, host)
	if err != nil {
		return err
	}
	defer player.Process.Kill()

	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	go http.Serve(listener, viewerPage(api, c, host))
	link := "http://" + listener.Addr().String() + "/"
	openBrowser(link)
	fmt.Println("Đang xem tại", link)
	fmt.Println("Đóng cửa sổ này để tắt camera.")

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, os.Interrupt, syscall.SIGTERM)
	done := make(chan error, 1)
	go func() { done <- player.Wait() }()
	select {
	case <-quit:
		return nil
	case err := <-done:
		return fmt.Errorf("go2rtc đã dừng: %v", err)
	}
}

func main() {
	if err := run(); err != nil {
		fmt.Println("Lỗi:", err)
		fmt.Println("Nhấn Enter để đóng.")
		fmt.Scanln()
		os.Exit(1)
	}
}
