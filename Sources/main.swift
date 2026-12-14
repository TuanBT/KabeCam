import AppKit

// MARK: - Cấu hình đọc từ .env

struct Config {
    var name: String
    var serial: String
    /// Để trống thì app tự tìm theo SN.
    var host: String
    var port: Int
    /// Cổng web của đầu ghi, dùng để hỏi danh sách bản ghi khi xem lại.
    var httpPort: Int
    var user: String
    var password: String
    var channels: [Int]
    /// Các kênh đang chọn để xem; để trống là xem tất cả.
    var shown: [Int]
    /// Cửa sổ luôn nổi trên cùng.
    var pinned: Bool
    /// 1 = luồng phụ (mượt), 0 = luồng chính (HD).
    var subtype: Int
    /// "auto", "16:9", "4:3" hoặc "fill".
    var aspect: String

    /// Thiếu file hoặc thiếu dòng nào thì màn đăng nhập để trống ô đó.
    init(envFile: String) {
        let text = (try? String(contentsOfFile: envFile, encoding: .utf8)) ?? ""
        var env: [String: String] = [:]
        for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let quote = value.first, "\"'".contains(quote), value.last == quote {
                value = String(value.dropFirst().dropLast())
            }
            env[line[..<eq].trimmingCharacters(in: .whitespaces)] = value
        }

        name = env["NAME"] ?? ""
        serial = (env["SN"] ?? "").uppercased()
        host = env["CAMERA_HOST"] ?? ""
        user = env["CAMERA_USER"] ?? "admin"
        password = env["CAMERA_PASSWORD"] ?? ""
        port = Int(env["CAMERA_PORT"] ?? "") ?? 554
        httpPort = Int(env["CAMERA_HTTP_PORT"] ?? "") ?? 80
        subtype = Int(env["CAMERA_SUBTYPE"] ?? "") ?? 1
        func numbers(_ key: String) -> [Int] {
            (env[key] ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        let list = numbers("CAMERA_CHANNELS")
        channels = list.isEmpty ? [1, 2, 3, 4] : list
        shown = numbers("VIEW_CHANNELS")
        pinned = env["PIN"] == "1"
        aspect = env["ASPECT"] ?? "auto"
    }

    /// Đủ thông tin để đăng nhập.
    var isComplete: Bool { !user.isEmpty && !password.isEmpty && !(serial.isEmpty && host.isEmpty) }

    /// Các kênh cần hiện, theo thứ tự trong `channels`.
    var visibleChannels: [Int] {
        let list = channels.filter(shown.contains)
        return list.isEmpty ? channels : list
    }

    /// Ghi thông tin đăng nhập và cài đặt vào .env. Chỉ sửa dòng nào thay đổi.
    func save(to envFile: String) {
        let old = Config(envFile: envFile)
        func joined(_ list: [Int]) -> String { list.map(String.init).joined(separator: ",") }
        let fields = [("NAME", name, old.name), ("SN", serial, old.serial), ("CAMERA_HOST", host, old.host),
                      ("CAMERA_USER", user, old.user), ("CAMERA_PASSWORD", password, old.password),
                      ("CAMERA_CHANNELS", joined(channels), joined(old.channels)),
                      ("CAMERA_SUBTYPE", String(subtype), String(old.subtype)), ("ASPECT", aspect, old.aspect),
                      ("VIEW_CHANNELS", joined(shown), joined(old.shown)),
                      ("PIN", pinned ? "1" : "0", old.pinned ? "1" : "0")]
        let changed = fields.filter { $0.1 != $0.2 }
        guard !changed.isEmpty else { return }

        var lines = ((try? String(contentsOfFile: envFile, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        for (key, value, _) in changed {
            let needsQuotes = value != value.trimmingCharacters(in: .whitespaces) || value.hasPrefix("\"") || value.hasPrefix("'")
            let line = needsQuotes ? "\(key)=\"\(value)\"" : "\(key)=\(value)"
            if let i = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\(key)=") }) {
                lines[i] = line
            } else {
                lines.append(line)
            }
        }
        do {
            let folder = URL(fileURLWithPath: envFile).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try lines.joined(separator: "\n").write(toFile: envFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: envFile)
        } catch {
            print("Không lưu được .env: \(error.localizedDescription)")
        }
    }

    /// "rtsp://tên:mật-khẩu@máy:cổng"
    func rtspBase(host: String, port: Int? = nil) -> String {
        // Mật khẩu có ký tự như @ : / # phải được mã hoá, nếu không URL bị hiểu sai.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: safe)! }
        return "rtsp://\(encode(user)):\(encode(password))@\(host):\(port ?? self.port)"
    }

    /// Đường dẫn xem trực tiếp của KBVision (cùng chuẩn Dahua).
    func url(host: String, channel: Int, hd: Bool = false) -> String {
        "\(rtspBase(host: host))/cam/realmonitor?channel=\(channel)&subtype=\(hd ? 0 : subtype)"
    }
}

// MARK: - Tìm thiết bị theo SN

/// Mở kết nối TCP, chờ tối đa `timeout` mili giây. Trả về socket đã kết nối, hoặc nil.
func openTCP(host: String, port: Int, timeout: Int32) -> Int32? {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(port).bigEndian
    guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { close(fd); return nil }

    let flags = fcntl(fd, F_GETFL)
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    _ = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    var waiter = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
    var status: Int32 = 0
    var size = socklen_t(MemoryLayout<Int32>.size)
    guard poll(&waiter, 1, timeout) == 1, getsockopt(fd, SOL_SOCKET, SO_ERROR, &status, &size) == 0, status == 0 else {
        close(fd)
        return nil
    }
    _ = fcntl(fd, F_SETFL, flags)
    // Ghi vào kết nối đã đóng thì báo lỗi, không làm app bị tắt.
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    return fd
}

/// Gửi một yêu cầu RTSP không kèm mật khẩu. Thiết bị KBVision trả lời kèm realm="Login to <SN>".
func rtspGreeting(host: String, port: Int) -> String? {
    guard let fd = openTCP(host: host, port: port, timeout: 1000) else { return nil }
    defer { close(fd) }

    let request = "DESCRIBE rtsp://\(host):\(port)/cam/realmonitor?channel=1&subtype=1 RTSP/1.0\r\nCSeq: 1\r\n\r\n"
    _ = request.withCString { send(fd, $0, strlen($0), 0) }
    var waiter = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    guard poll(&waiter, 1, 2000) == 1 else { return nil }
    var buffer = [UInt8](repeating: 0, count: 2048)
    let count = recv(fd, &buffer, buffer.count, 0)
    guard count > 0 else { return nil }
    return String(decoding: buffer[..<count], as: UTF8.self)
}

/// Quét mạng của Mac, cộng thêm lớp modem phía trước router (192.168.1.x, 192.168.0.x).
func findHost(serial: String, port: Int) -> String? {
    let own = Host.current().addresses
        .filter { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") || $0.hasPrefix("172.") }
        .map { $0.split(separator: ".").dropLast().joined(separator: ".") }
    var networks: [String] = []
    for network in own + ["192.168.1", "192.168.0"] where !networks.contains(network) {
        networks.append(network)
    }

    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 64
    let lock = NSLock()
    var found: String?
    for network in networks {
        for i in 1...254 {
            let host = "\(network).\(i)"
            queue.addOperation {
                guard let reply = rtspGreeting(host: host, port: port),
                      reply.uppercased().contains("LOGIN TO \(serial)\"") else { return }
                lock.lock()
                found = host
                lock.unlock()
                queue.cancelAllOperations()
            }
        }
    }
    queue.waitUntilAllOperationsAreFinished()
    return found
}

// MARK: - Giao diện

/// Các cỡ hình mà đầu ghi bóp ngang từ 16:9 để tiết kiệm băng thông.
let squeezedSizes = ["704x576", "704x480", "352x288", "352x240", "960x576", "960x480"]

final class CameraView: NSView {
    var aspect = "auto" { didSet { needsLayout = true } }
    var onDoubleClick: () -> Void = {}
    private var pixels = NSSize.zero
    private let picture = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let name: String
    private var showingStatus = false
    /// Hình đang hiện, dùng khi chụp ảnh.
    var image: NSImage? { picture.image }

    init(name: String) {
        self.name = name
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        picture.imageScaling = .scaleAxesIndependently
        // Chỉ một con số nhỏ ở góc, đủ để biết đang xem camera nào.
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .white
        label.drawsBackground = true
        label.backgroundColor = NSColor.black.withAlphaComponent(0.6)
        addSubview(picture)
        addSubview(label)
        show(status: "Đang chờ…")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        picture.frame = pictureFrame()
        label.sizeToFit()
        label.frame.origin = NSPoint(x: 6, y: bounds.height - label.frame.height - 6)
    }

    /// Khung vẽ hình, giữ đúng tỉ lệ và canh giữa.
    private func pictureFrame() -> NSRect {
        if aspect == "fill" || pixels.height == 0 { return bounds }
        let ratio: CGFloat
        switch aspect {
        case "16:9": ratio = 16.0 / 9
        case "4:3": ratio = 4.0 / 3
        default:
            let squeezed = squeezedSizes.contains("\(Int(pixels.width))x\(Int(pixels.height))")
            ratio = squeezed ? 16.0 / 9 : pixels.width / pixels.height
        }
        let width = min(bounds.width, bounds.height * ratio)
        let height = width / ratio
        return NSRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }

    // Nhận chuột cho cả ô, kể cả khi bấm trúng phần hình.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick() }
    }

    /// `clear: false` giữ lại hình cũ, ví dụ khi đang tải đoạn bản ghi mới.
    func show(status: String, clear: Bool = true) {
        if clear { picture.image = nil }
        label.stringValue = " \(name) · \(status) "
        showingStatus = true
        needsLayout = true
    }

    func show(image: NSImage) {
        if let rep = image.representations.first {
            let size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            if size != pixels {
                pixels = size
                needsLayout = true
            }
        }
        if showingStatus {
            showingStatus = false
            label.stringValue = " \(name) "
            needsLayout = true
        }
        picture.image = image
    }
}

/// Chia đều cửa sổ thành lưới.
final class GridView: NSView {
    /// Camera đang phóng to, phủ kín cửa sổ.
    var zoomed: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let zoomed { addSubview(zoomed) }
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let cells = subviews.filter { $0 !== zoomed }
        cells.forEach { $0.isHidden = zoomed != nil }
        zoomed?.frame = bounds
        guard !cells.isEmpty else { return }
        let columns = Int(Double(cells.count).squareRoot().rounded(.up))
        let rows = (cells.count + columns - 1) / columns
        let width = bounds.width / CGFloat(columns)
        let height = bounds.height / CGFloat(rows)
        for (i, view) in cells.enumerated() {
            view.frame = NSRect(x: CGFloat(i % columns) * width,
                                y: bounds.height - CGFloat(i / columns + 1) * height,
                                width: width, height: height).insetBy(dx: 1, dy: 1)
        }
    }
}

final class LoginView: NSView {
    var config: Config
    var onSubmit: (Config) -> Void = { _ in }

    private let nameField = NSTextField()
    private let serialField = NSTextField()
    private let userField = NSTextField()
    private let passwordField = NSSecureTextField()
    private let button = NSButton(title: "Đăng nhập", target: nil, action: nil)
    private let status = NSTextField(wrappingLabelWithString: "")

    init(config: Config) {
        self.config = config
        super.init(frame: .zero)

        nameField.stringValue = config.name
        nameField.placeholderString = "Không bắt buộc"
        serialField.stringValue = config.serial
        serialField.placeholderString = "In trên tem của đầu ghi"
        userField.stringValue = config.user
        passwordField.stringValue = config.password

        let title = NSTextField(labelWithString: "KabeCam")
        title.font = .boldSystemFont(ofSize: 28)

        let rows: [(String, NSTextField)] = [("Tên", nameField), ("Số SN", serialField),
                                             ("Tên đăng nhập", userField), ("Mật khẩu", passwordField)]
        let form = NSGridView(views: rows.map { [NSTextField(labelWithString: $0.0), $0.1] })
        form.column(at: 0).xPlacement = .trailing
        form.rowAlignment = .firstBaseline
        form.rowSpacing = 10
        rows.forEach { $0.1.widthAnchor.constraint(equalToConstant: 260).isActive = true }

        button.target = self
        button.action = #selector(submit)
        button.keyEquivalent = "\r"
        button.controlSize = .large
        status.alignment = .center
        status.widthAnchor.constraint(equalToConstant: 380).isActive = true

        let stack = NSStackView(views: [title, form, button, status])
        stack.orientation = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        stack.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func submit() {
        var entered = config
        entered.name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        entered.serial = serialField.stringValue.trimmingCharacters(in: .whitespaces).uppercased()
        entered.user = userField.stringValue.trimmingCharacters(in: .whitespaces)
        entered.password = passwordField.stringValue
        // IP ghi sẵn trong .env chỉ đúng với SN đi kèm nó.
        if entered.serial != config.serial { entered.host = "" }

        if !entered.isComplete {
            show(error: "Điền đủ số SN, tên đăng nhập và mật khẩu")
            return
        }
        onSubmit(entered)
    }

    func show(progress: String) {
        button.isEnabled = false
        status.textColor = .secondaryLabelColor
        status.stringValue = progress
    }

    func show(error: String) {
        button.isEnabled = true
        status.textColor = .systemRed
        status.stringValue = error
    }

    func reset() {
        button.isEnabled = true
        status.stringValue = ""
    }
}

// MARK: - Nhận hình qua ffmpeg

enum Failure {
    case wrongPassword, noChannel, unreachable
    /// Luồng tự kết thúc, không có lỗi (ví dụ phát hết đoạn bản ghi).
    case ended
    case other(String)

    init(log: String) {
        if log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self = .ended
        } else if log.contains("401 Unauthorized") || log.contains("403 Forbidden") {
            self = .wrongPassword
        } else if log.contains("404 Not Found") || log.contains("400 Bad Request") {
            self = .noChannel
        } else if ["Connection refused", "timed out", "No route to host", "unreachable", "resolve"].contains(where: { log.contains($0) }) {
            self = .unreachable
        } else {
            // Không bao giờ in mật khẩu ra màn hình.
            let clean = log.replacingOccurrences(of: #"rtsp://\S*@"#, with: "rtsp://***@", options: .regularExpression)
            self = .other(clean.split(separator: "\n").last.map(String.init) ?? "Mất kết nối")
        }
    }

    var message: String {
        switch self {
        case .wrongPassword: return "Sai tên đăng nhập hoặc mật khẩu (hoặc tài khoản đang bị khoá)"
        case .noChannel: return "Không có kênh này"
        case .unreachable: return "Không kết nối được, kiểm tra IP, cổng và mạng"
        case .ended: return "Mất kết nối"
        case .other(let text): return text
        }
    }
}

final class CameraStream {
    static let fps = 12
    let channel: Int
    let view: CameraView
    var onPlaying: () -> Void = {}
    var onFrame: () -> Void = {}
    var onFailure: (Failure) -> Void = { _ in }
    /// Dùng khi xem lại: luồng dừng thì báo ra ngoài, không tự kết nối lại.
    var onEnd: ((Failure) -> Void)?

    /// Giữ hình cũ trong lúc chờ hình mới.
    var keepsPicture = false
    private let url: String
    /// Đầu ghi gửi nhanh gấp `speed` lần; dồn lại để hiện đúng 12 hình mỗi giây.
    private let speed: Int
    private let maxWidth: Int
    /// Phát lại bản ghi: khi tua đầu ghi chỉ gửi khoảng 1 hình mỗi giây, nên không chờ dò luồng,
    /// giải mã từng hình một (nếu không, hình đầu tiên có thể mất hơn 10 giây mới hiện).
    private let fastStart: Bool
    private var process: Process?
    private var stopped = false

    init(channel: Int, url: String, view: CameraView? = nil, speed: Int = 1, maxWidth: Int = 1280, fastStart: Bool = false) {
        self.channel = channel
        self.url = url
        self.view = view ?? CameraView(name: "\(channel)")
        self.speed = speed
        self.maxWidth = maxWidth
        self.fastStart = fastStart
    }

    func start() {
        guard !stopped else { return }
        view.show(status: "Đang kết nối…", clear: !keepsPicture)

        let process = Process()
        let video = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = [
            "-hide_banner", "-loglevel", "error", "-nostdin",
            "-rtsp_transport", "tcp", "-timeout", "10000000",
        ] + (fastStart ? ["-flags", "low_delay", "-analyzeduration", "0", "-probesize", "32", "-fpsprobesize", "0"] : []) + [
            "-i", url,
            "-an", "-vf", (speed > 1 ? "setpts=PTS/\(speed)," : "") + "fps=\(CameraStream.fps),scale='min(\(maxWidth),iw)':-2",
            "-pix_fmt", "yuvj420p",
            "-f", "image2pipe", "-c:v", "mjpeg", "-q:v", "5", "pipe:1",
        ]
        process.standardOutput = video
        process.standardError = errors
        do { try process.run() } catch {
            view.show(status: "Không chạy được ffmpeg")
            return
        }
        self.process = process

        // Đọc stderr song song để ffmpeg không bị kẹt khi bộ đệm đầy.
        var log = Data()
        let logDone = DispatchGroup()
        DispatchQueue.global().async(group: logDone) {
            while true {
                let chunk = errors.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                log = Data((log + chunk).suffix(4000))
            }
        }

        // ffmpeg xuất một chuỗi ảnh JPEG; cắt theo dấu kết thúc ảnh FF D9.
        Thread.detachNewThread {
            var buffer = Data()
            var playing = false
            var open = true
            while open {
                autoreleasepool {
                    let chunk = video.fileHandleForReading.availableData
                    if chunk.isEmpty { open = false; return }
                    buffer.append(chunk)
                    while let end = buffer.range(of: Data([0xFF, 0xD9])) {
                        let jpeg = Data(buffer[..<end.upperBound])
                        buffer = Data(buffer[end.upperBound...])
                        guard let image = NSImage(data: jpeg) else { continue }
                        let isFirst = !playing
                        playing = true
                        DispatchQueue.main.async {
                            guard !self.stopped else { return }
                            self.view.show(image: image)
                            self.onFrame()
                            if isFirst {
                                print("Kênh \(self.channel): đang phát")
                                self.onPlaying()
                            }
                        }
                    }
                }
            }
            process.waitUntilExit()
            logDone.wait()
            DispatchQueue.main.async { self.finished(log: String(decoding: log, as: UTF8.self)) }
        }
    }

    private func finished(log: String) {
        guard !stopped else { return }
        let failure = Failure(log: log)
        if let onEnd {
            onEnd(failure)
            return
        }
        view.show(status: failure.message)
        print("Kênh \(channel): \(failure.message)")
        onFailure(failure)
        if !stopped {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.start() }
        }
    }

    func stop() {
        stopped = true
        process?.terminate()
    }
}

/// Icon thanh menu: một camera an ninh dạng dome gắn trần.
/// Vẽ một màu để macOS tự đổi theo nền sáng hoặc tối.
func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
        }
        let context = NSGraphicsContext.current
        NSColor.black.setFill()
        // Đế gắn trần
        NSBezierPath(roundedRect: NSRect(x: 1, y: 11.8, width: 16, height: 3), xRadius: 1.2, yRadius: 1.2).fill()
        // Vòm kính
        let dome = NSBezierPath()
        dome.appendArc(withCenter: NSPoint(x: 9, y: 10.6), radius: 7.2, startAngle: 180, endAngle: 360)
        dome.close()
        dome.fill()
        // Ống kính
        context?.compositingOperation = .destinationOut
        circle(9, 7.2, 2.8)
        context?.compositingOperation = .sourceOver
        circle(9, 7.2, 1.4)
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "KabeCam"
    return image
}

// MARK: - Ứng dụng

final class Viewer: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let envFile: String
    private let login: LoginView
    private var window: NSWindow!
    private var statusItem: NSStatusItem!
    /// Đang đăng nhập nhưng cửa sổ đã đóng, nên tạm ngừng tải video.
    private var paused = false
    private var streams: [CameraStream] = []
    private var waiting: [CameraStream] = []
    private var loggedIn = false
    private var host = ""
    private var grid: GridView?
    private var zoom: CameraStream?
    private var playback: PlaybackView?
    private let signOutButton = NSButton(title: "Đăng xuất", target: nil, action: nil)
    private let playbackButton = NSButton(title: "Xem lại", target: nil, action: nil)
    private let pinButton = NSButton(title: "Ghim", target: nil, action: nil)
    private let settingsButton = NSButton(title: "Cài đặt", target: nil, action: nil)
    private let titlebarButtons = NSStackView()
    private let pinItem = NSMenuItem(title: "Ghim lên trên cùng", action: nil, keyEquivalent: "p")
    /// Chọn kênh khi xem trực tiếp; màn xem lại có nút riêng.
    private let picker = ChannelPicker()
    /// Tăng mỗi lần đăng nhập/đăng xuất để bỏ qua kết quả của lần trước.
    private var session = 0

    init(envFile: String) {
        self.envFile = envFile
        login = LoginView(config: Config(envFile: envFile))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "KabeCam"
        window.contentView = login
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        buildMenu()
        buildTitlebar()
        buildStatusItem()
        applyPin()
        NSApp.activate(ignoringOtherApps: true)
        login.onSubmit = { [self] in signIn($0) }
        // Bản riêng có sẵn tài khoản thì vào thẳng.
        if bundledAccount != nil, login.config.isComplete { signIn(login.config) }
    }

    private func signIn(_ config: Config) {
        endSession()
        if !config.host.isEmpty {
            connect(config, host: config.host)
            return
        }
        let current = session
        login.show(progress: "Đang tìm đầu ghi theo SN…")
        print("Đang tìm đầu ghi theo SN…")
        DispatchQueue.global(qos: .userInitiated).async {
            let host = findHost(serial: config.serial, port: config.port)
            DispatchQueue.main.async {
                guard current == self.session else { return }
                guard let host else {
                    self.fail("Không tìm thấy SN này. Kiểm tra lại SN, và Mac phải cùng mạng nhà với đầu ghi.")
                    return
                }
                print("Tìm thấy ở \(host)")
                self.connect(config, host: host)
            }
        }
    }

    private func connect(_ config: Config, host: String) {
        login.show(progress: "Đang đăng nhập…")
        streams = config.visibleChannels.map { liveStream(config, host: host, channel: $0) }
        // Chỉ thử một kênh trước. Nếu mật khẩu sai mà mở tất cả cùng lúc,
        // đầu ghi có thể khoá tài khoản vì đăng nhập sai nhiều lần.
        waiting = streams
        startNext()
    }

    private func liveStream(_ config: Config, host: String, channel: Int) -> CameraStream {
        let stream = CameraStream(channel: channel, url: config.url(host: host, channel: channel))
        var failedBefore = false
        stream.onPlaying = { [self] in
            showCameras(config, host: host)
            while !waiting.isEmpty { startNext() }
        }
        stream.onFailure = { [self] failure in
            switch failure {
            case .wrongPassword:
                fail(failure.message)
                return
            case .noChannel:
                // Đăng nhập được, chỉ là không có kênh này.
                showCameras(config, host: host)
            default:
                if !loggedIn {
                    fail(failure.message)
                    return
                }
            }
            if !failedBefore {
                failedBefore = true
                startNext()
            }
        }
        return stream
    }

    private func showCameras(_ config: Config, host: String) {
        guard !loggedIn else { return }
        loggedIn = true
        var config = config
        // Có thể vừa bấm Ghim trong lúc đang đăng nhập.
        config.pinned = login.config.pinned
        config.save(to: envFile)
        login.config = config
        login.reset()

        let grid = GridView()
        for stream in streams {
            prepare(stream.view, channel: stream.channel, aspect: config.aspect)
            grid.addSubview(stream.view)
        }
        self.grid = grid
        self.host = host
        signOutButton.isHidden = false
        playbackButton.title = "Xem lại"
        playbackButton.isHidden = false
        picker.set(channels: config.channels, selected: config.visibleChannels)
        picker.button.isHidden = false
        window.contentView = grid
        window.title = "\(config.name.isEmpty ? "KabeCam" : config.name) · \(host)"
    }

    private func prepare(_ view: CameraView, channel: Int, aspect: String) {
        view.aspect = aspect
        view.onDoubleClick = { [self] in zoomIn(channel) }
    }

    /// Đổi các camera đang xem; lựa chọn dùng chung cho xem trực tiếp và xem lại.
    private func select(_ channels: [Int]) {
        // Chọn đủ thì để trống, để sau này thêm camera vẫn hiện hết.
        login.config.shown = channels == login.config.channels ? [] : channels
        login.config.save(to: envFile)
        picker.set(channels: login.config.channels, selected: login.config.visibleChannels)
        if playback == nil { updateGrid() }
    }

    /// Thêm, bớt camera trong lưới cho khớp lựa chọn; camera đang phát thì để nguyên.
    private func updateGrid() {
        guard loggedIn, let grid else { return }
        zoomOut()
        let config = login.config
        let wanted = config.visibleChannels
        let removed = streams.filter { !wanted.contains($0.channel) }
        streams = wanted.map { channel in
            if let stream = streams.first(where: { $0.channel == channel }) { return stream }
            let stream = liveStream(config, host: host, channel: channel)
            prepare(stream.view, channel: channel, aspect: config.aspect)
            if waiting.isEmpty { stream.start() } else { waiting.append(stream) }
            return stream
        }
        for stream in removed {
            stream.stop()
            if let i = waiting.firstIndex(where: { $0 === stream }) {
                waiting.remove(at: i)
            } else {
                // Có thể đây là kênh đang thử kết nối đầu tiên: để kênh kế tiếp thử thay.
                startNext()
            }
        }
        grid.subviews = streams.map { $0.view }
        grid.needsLayout = true
    }

    private func startNext() {
        if !waiting.isEmpty { waiting.removeFirst().start() }
    }

    private func endSession() {
        session += 1
        loggedIn = false
        zoomOut()
        playback?.stop()
        playback = nil
        grid = nil
        signOutButton.isHidden = true
        playbackButton.isHidden = true
        picker.close()
        picker.button.isHidden = true
        waiting = []
        streams.forEach { $0.stop() }
        streams = []
    }

    /// Quay về màn đăng nhập và báo lỗi.
    private func fail(_ message: String) {
        print(message)
        showLogin()
        login.show(error: message)
    }

    private func showLogin() {
        endSession()
        window.title = "KabeCam"
        window.contentView = login
    }

    @objc private func signOut() {
        paused = false
        showWindow()
        showLogin()
        login.reset()
    }

    // MARK: Icon trên thanh menu

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = menuBarIcon()
        statusItem.button?.toolTip = "KabeCam"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Dựng lại mỗi lần mở để đúng với trạng thái hiện tại.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            return item
        }
        let signedIn = loggedIn || paused

        add("Mở KabeCam", #selector(showWindow))
        if signedIn {
            menu.addItem(.separator())
            let shown = login.config.visibleChannels
            add("Tất cả camera", #selector(showAllCameras)).state = shown == login.config.channels ? .on : .off
            for channel in login.config.channels {
                let item = add("Kênh \(channel)", #selector(toggleCamera(_:)))
                item.tag = channel
                item.state = shown.contains(channel) ? .on : .off
            }
            menu.addItem(.separator())
            add("Xem lại", #selector(openPlayback)).state = playback == nil ? .off : .on
        }
        menu.addItem(.separator())
        add("Ghim lên trên cùng", #selector(togglePin)).state = login.config.pinned ? .on : .off
        add("Toàn màn hình", #selector(fullScreen))
        add("Cài đặt…", #selector(openSettings), key: ",")
        add("Giới thiệu KabeCam", #selector(showAbout))
        if signedIn { add("Đăng xuất", #selector(signOut)) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Thoát KabeCam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if paused {
            paused = false
            reconnect(login.config)
        }
    }

    @objc private func showAllCameras() {
        showWindow()
        leavePlayback()
        select(login.config.channels)
    }

    /// Đánh dấu thêm hoặc bỏ một camera.
    @objc private func toggleCamera(_ item: NSMenuItem) {
        showWindow()
        leavePlayback()
        var next = Set(login.config.visibleChannels)
        if next.remove(item.tag) == nil { next.insert(item.tag) }
        if !next.isEmpty { select(login.config.channels.filter(next.contains)) }
    }

    // MARK: Ghim

    @objc private func togglePin() {
        login.config.pinned.toggle()
        login.config.save(to: envFile)
        applyPin()
    }

    /// Ghim: cửa sổ nổi trên mọi app khác và đi theo khi chuyển sang màn hình ảo (Space) khác.
    private func applyPin() {
        let pinned = login.config.pinned
        window.level = pinned ? .floating : .normal
        window.collectionBehavior = pinned ? [.managed, .canJoinAllSpaces, .fullScreenPrimary] : [.managed, .fullScreenPrimary]
        pinButton.state = pinned ? .on : .off
        pinButton.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pinItem.state = pinned ? .on : .off
    }

    // MARK: Xem lại

    @objc private func openPlayback() {
        showWindow()
        guard loggedIn, playback == nil else { return }
        // Đang phóng to một camera thì xem lại camera đó, không thì xem cả lưới.
        let channel = zoom?.channel
        // Tắt xem trực tiếp cho đỡ tốn mạng; quay lại sẽ mở lại.
        zoomOut()
        waiting = []
        streams.forEach { $0.stop() }
        let view = PlaybackView(config: login.config, host: host, focus: channel)
        view.onSelect = { [self] in select($0) }
        playback = view
        playbackButton.title = "Trực tiếp"
        picker.close()
        picker.button.isHidden = true
        window.contentView = view
        view.begin()
    }

    private func leavePlayback() {
        if playback != nil { reconnect(login.config) }
    }

    @objc private func togglePlayback() {
        if playback == nil { openPlayback() } else { leavePlayback() }
    }

    @objc private func fullScreen() {
        showWindow()
        window.toggleFullScreen(nil)
    }

    @objc private func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let credits = NSAttributedString(
            string: "Xem camera KBVision (Kabe) qua mạng nội bộ.\nDự án cá nhân, không phải ứng dụng chính thức của KBVision.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: centered])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// Đóng cửa sổ thì ngừng tải video; app vẫn nằm trên thanh menu.
    func windowWillClose(_ notification: Notification) {
        paused = loggedIn
        endSession()
        login.reset()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return true
    }

    /// Đã đăng nhập rồi nên mở lại lưới ngay, không quay về màn đăng nhập.
    private func reconnect(_ config: Config) {
        let host = self.host
        endSession()
        connect(config, host: host)
        showCameras(config, host: host)
    }

    /// Bấm đúp: xem một camera ở chất lượng HD. Bấm đúp lần nữa để quay lại.
    private func zoomIn(_ channel: Int) {
        let config = login.config
        let stream = CameraStream(channel: channel, url: config.url(host: host, channel: channel, hd: true))
        stream.view.aspect = config.aspect
        stream.view.onDoubleClick = { [self] in zoomOut() }
        stream.onFailure = { [weak stream] failure in
            if case .wrongPassword = failure { stream?.stop() }
        }
        zoom = stream
        grid?.zoomed = stream.view
        stream.start()
    }

    private func zoomOut() {
        zoom?.stop()
        zoom = nil
        grid?.zoomed = nil
    }

    private func buildTitlebar() {
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Cài đặt")
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.toolTip = "Cài đặt (⌘,)"
        signOutButton.image = NSImage(systemSymbolName: "rectangle.portrait.and.arrow.right", accessibilityDescription: "Đăng xuất")
        signOutButton.toolTip = "Đăng xuất (⌘L)"
        signOutButton.target = self
        signOutButton.action = #selector(signOut)
        signOutButton.isHidden = true

        playbackButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        playbackButton.toolTip = "Xem lại bản ghi / quay về trực tiếp (⌘R)"
        playbackButton.target = self
        playbackButton.action = #selector(togglePlayback)
        playbackButton.isHidden = true

        picker.onChange = { [self] in select($0) }
        picker.button.isHidden = true

        pinButton.setButtonType(.pushOnPushOff)
        pinButton.imageHugsTitle = true
        pinButton.target = self
        pinButton.action = #selector(togglePin)
        pinButton.toolTip = "Ghim cửa sổ luôn nổi trên cùng (⌘P)"

        // Dồn các nút về bên phải, kể cả khi có nút đang ẩn.
        let all = [pinButton, picker.button, playbackButton, signOutButton, settingsButton]
        all.forEach { $0.setContentHuggingPriority(.defaultHigh, for: .horizontal) }
        titlebarButtons.setViews(all, in: .trailing)
        titlebarButtons.alignment = .centerY
        titlebarButtons.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        titlebarButtons.setHuggingPriority(.defaultLow, for: .horizontal)
        fitTitlebar()
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = titlebarButtons
        accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)
    }

    /// Cửa sổ hẹp (ví dụ ghim ở một góc màn hình) thì nút chỉ còn biểu tượng, để không đè lên nhau.
    private func fitTitlebar() {
        let compact = window.frame.width < 760
        for button in [pinButton, playbackButton, settingsButton] {
            button.imagePosition = compact ? .imageOnly : .imageLeading
        }
        signOutButton.imagePosition = compact ? .imageOnly : .noImage
        picker.compact = compact
        titlebarButtons.setFrameSize(NSSize(width: compact ? 240 : 540, height: 30))
    }

    func windowDidResize(_ notification: Notification) { fitTitlebar() }

    @objc private func openSettings() {
        showWindow()
        if window.attachedSheet != nil { return }
        let config = login.config

        let quality = NSPopUpButton()
        quality.addItems(withTitles: ["Mượt (nhẹ máy)", "Nét (HD)"])
        quality.selectItem(at: config.subtype == 0 ? 1 : 0)

        let ratios = [("auto", "Tự động"), ("16:9", "16:9"), ("4:3", "4:3"), ("fill", "Lấp đầy ô")]
        let ratio = NSPopUpButton()
        ratio.addItems(withTitles: ratios.map { $0.1 })
        ratio.selectItem(at: ratios.firstIndex { $0.0 == config.aspect } ?? 0)

        let counts = Array(Set([1, 4, 8, 9, 16, config.channels.count])).sorted()
        let count = NSPopUpButton()
        count.addItems(withTitles: counts.map(String.init))
        count.selectItem(at: counts.firstIndex(of: config.channels.count)!)

        let form = NSGridView(views: [
            [NSTextField(labelWithString: "Chất lượng"), quality],
            [NSTextField(labelWithString: "Tỉ lệ hình"), ratio],
            [NSTextField(labelWithString: "Số camera"), count],
        ])
        form.column(at: 0).xPlacement = .trailing
        form.rowSpacing = 10
        form.frame = NSRect(origin: .zero, size: form.fittingSize)

        let alert = NSAlert()
        alert.messageText = "Cài đặt"
        alert.informativeText = "Mẹo: bấm đúp vào một camera để phóng to."
        alert.accessoryView = form
        alert.addButton(withTitle: "Lưu")
        alert.addButton(withTitle: "Huỷ")
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            var changed = login.config
            changed.subtype = quality.indexOfSelectedItem == 1 ? 0 : 1
            changed.aspect = ratios[ratio.indexOfSelectedItem].0
            let wanted = counts[count.indexOfSelectedItem]
            if wanted != changed.channels.count {
                changed.channels = Array(1...wanted)
                changed.shown = []
            }
            apply(changed)
        }
    }

    private func apply(_ config: Config) {
        let old = login.config
        login.config = config
        config.save(to: envFile)
        guard loggedIn else { return }
        if config.subtype != old.subtype || config.channels != old.channels {
            reconnect(config)
        } else {
            streams.forEach { $0.view.aspect = config.aspect }
            zoom?.view.aspect = config.aspect
            playback?.aspect = config.aspect
        }
    }

    private func buildMenu() {
        let menu = NSMenu()
        func add(_ submenu: NSMenu) {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }

        let main = NSMenu()
        main.addItem(withTitle: "Giới thiệu KabeCam", action: #selector(showAbout), keyEquivalent: "").target = self
        main.addItem(withTitle: "Cài đặt…", action: #selector(openSettings), keyEquivalent: ",").target = self
        main.addItem(withTitle: "Xem lại", action: #selector(openPlayback), keyEquivalent: "r").target = self
        main.addItem(withTitle: "Đăng xuất", action: #selector(signOut), keyEquivalent: "l").target = self
        pinItem.action = #selector(togglePin)
        pinItem.target = self
        main.addItem(pinItem)
        main.addItem(withTitle: "Toàn màn hình", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        main.addItem(withTitle: "Thoát KabeCam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(main)

        // Không có menu này thì không dán được mật khẩu vào ô nhập.
        let edit = NSMenu(title: "Sửa")
        edit.addItem(withTitle: "Cắt", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Sao chép", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Dán", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Chọn tất cả", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit)

        NSApp.mainMenu = menu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        playback?.stop()
        zoom?.stop()
        streams.forEach { $0.stop() }
    }
}

// MARK: - Khởi động

setbuf(stdout, nil)

// Bản riêng gắn sẵn ffmpeg trong app; các bản khác dùng ffmpeg của Homebrew.
let ffmpegPath = [Bundle.main.path(forAuxiliaryExecutable: "ffmpeg"), "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
    .compactMap { $0 }
    .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? ""
if ffmpegPath.isEmpty {
    print("Chưa có ffmpeg. Cài bằng lệnh: brew install ffmpeg")
    // Mở app bằng cách bấm đúp thì không thấy dòng in ra, nên hiện thêm hộp thoại.
    NSApplication.shared.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "KabeCam cần ffmpeg"
    alert.informativeText = "Mở Terminal, chạy lệnh: brew install ffmpeg\nSau đó mở lại KabeCam."
    alert.runModal()
    exit(1)
}

// run.command truyền .env của project; mở thẳng KabeCam.app thì dùng thư mục riêng của app.
let envFile = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
    ?? NSHomeDirectory() + "/Library/Application Support/KabeCam/.env"

// Chỉ bản riêng (build.sh --private) mới có file này. Đã lưu tài khoản từ trước thì giữ nguyên.
let bundledAccount = Bundle.main.path(forResource: "account", ofType: "env")
if let bundledAccount, !Config(envFile: envFile).isComplete {
    do {
        let text = try String(contentsOfFile: bundledAccount, encoding: .utf8)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: envFile).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try text.write(toFile: envFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: envFile)
    } catch {
        print("Không lưu được tài khoản gắn sẵn: \(error.localizedDescription)")
    }
}

let app = NSApplication.shared
let viewer = Viewer(envFile: envFile)
app.delegate = viewer
app.setActivationPolicy(.regular)
app.run()
