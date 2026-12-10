import AppKit

// MARK: - Hỏi đầu ghi qua web (chuẩn Dahua)

/// Những lúc có ghi hình trong một ngày, tính bằng giây kể từ 0 giờ.
typealias Spans = [Range<Int>]

enum Search {
    case found(Spans)
    case wrongPassword
    /// Đầu ghi không trả lời được câu hỏi này (ví dụ cổng web bị tắt).
    case unavailable
}

private func formatter(_ pattern: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = pattern
    return formatter
}

/// 3725 -> "01:02:05"; `seconds: false` -> "01:02".
private func clockText(_ second: Int, seconds: Bool = true) -> String {
    let text = String(format: "%02d:%02d", second / 3600, second / 60 % 60)
    return seconds ? text + String(format: ":%02d", second % 60) : text
}

/// 950 -> "15 phút 50 giây".
private func durationText(_ seconds: Int) -> String {
    var parts: [String] = []
    if seconds >= 3600 { parts.append("\(seconds / 3600) giờ") }
    if seconds % 3600 >= 60 { parts.append("\(seconds / 60 % 60) phút") }
    if seconds < 3600, seconds % 60 > 0 { parts.append("\(seconds % 60) giây") }
    return parts.joined(separator: " ")
}

extension Config {
    /// Đường dẫn phát lại bản ghi từ lúc `start` tới `end` (giờ của đầu ghi).
    func playbackURL(host: String, port: Int? = nil, channel: Int, from start: Date, to end: Date) -> String {
        let time = formatter("yyyy_MM_dd_HH_mm_ss")
        return "\(rtspBase(host: host, port: port))/cam/playback?channel=\(channel)"
            + "&starttime=\(time.string(from: start))&endtime=\(time.string(from: end))"
    }
}

/// Gọi một trang trong /cgi-bin/ của đầu ghi. Trả về mã HTTP và nội dung.
private func recorderRequest(_ config: Config, host: String, _ path: String) -> (status: Int, body: String) {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    process.arguments = ["--silent", "--globoff", "--max-time", "10", "--digest", "--config", "-",
                         "--write-out", "\n%{http_code}", "http://\(host):\(config.httpPort)/cgi-bin/\(path)"]
    process.standardInput = input
    process.standardOutput = output
    do { try process.run() } catch { return (0, "") }
    // Mật khẩu đưa qua stdin để không hiện trong danh sách tiến trình.
    let account = "\(config.user):\(config.password)"
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    input.fileHandleForWriting.write(Data("user = \"\(account)\"\n".utf8))
    input.fileHandleForWriting.closeFile()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard let cut = text.lastIndex(of: "\n") else { return (0, "") }
    return (Int(text[text.index(after: cut)...]) ?? 0, String(text[..<cut]))
}

/// Giờ hiện tại của đầu ghi. `status` là mã HTTP (401: sai mật khẩu).
func recorderClock(_ config: Config, host: String) -> (status: Int, time: Date?) {
    let reply = recorderRequest(config, host: host, "global.cgi?action=getCurrentTime")
    // Dạng: result=2026-12-10 20:56:10
    let value = reply.body.split(separator: "=").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return (reply.status, reply.status == 200 ? formatter("yyyy-MM-dd HH:mm:ss").date(from: value) : nil)
}

/// Đầu ghi (chuẩn Dahua) ghi múi giờ bằng số thứ tự trong danh sách này: số phút lệch so với GMT.
private let recorderZones = [0, 60, 120, 180, 210, 240, 270, 300, 330, 345, 360, 390, 420, 480, 540, 570, 600, 660, 720, 780,
                             -60, -120, -180, -210, -240, -300, -360, -420, -480, -540, -600, -660, -720]

/// Đặt múi giờ và giờ đầu ghi theo máy này, rồi bật tự chỉnh giờ qua Internet (NTP).
func fixRecorderClock(_ config: Config, host: String) -> Bool {
    // Đặt múi giờ trước: nếu sai (ví dụ đang để GMT+8), tự chỉnh giờ sẽ làm đồng hồ lệch cả tiếng.
    let zone = recorderZones.firstIndex(of: TimeZone.current.secondsFromGMT() / 60)
    if let zone {
        let set = recorderRequest(config, host: host, "configManager.cgi?action=setConfig&NTP.TimeZone=\(zone)")
        guard set.status == 200, set.body.contains("OK") else { return false }
    }
    let now = Date()
    let time = formatter("yyyy-M-d").string(from: now) + "%20" + formatter("HH:mm:ss").string(from: now)
    let set = recorderRequest(config, host: host, "global.cgi?action=setCurrentTime&time=\(time)")
    guard set.status == 200, set.body.contains("OK") else { return false }
    // Đầu ghi không có múi giờ của máy này thì thôi, không bật tự chỉnh.
    guard zone != nil else { return true }
    // Giữ máy chủ giờ đang cài sẵn; chưa có thì dùng pool.ntp.org.
    let ntp = recorderRequest(config, host: host, "configManager.cgi?action=getConfig&name=NTP").body
    let hasServer = ntp.split(whereSeparator: \.isNewline).contains { $0.contains("NTP.Address=") && !$0.hasSuffix("=") }
    _ = recorderRequest(config, host: host, "configManager.cgi?action=setConfig&NTP.Enable=true"
        + (hasServer ? "" : "&NTP.Address=pool.ntp.org"))
    return true
}

/// Hỏi đầu ghi trong ngày bắt đầu lúc `day`, kênh này ghi hình những lúc nào.
func searchRecordings(_ config: Config, host: String, channel: Int, day: Date) -> Search {
    let created = recorderRequest(config, host: host, "mediaFileFind.cgi?action=factory.create")
    if created.status == 401 { return .wrongPassword }
    guard created.status == 200, let last = created.body.split(separator: "=").last else { return .unavailable }
    let id = last.trimmingCharacters(in: .whitespacesAndNewlines)
    // Đầu ghi đòi "action" đứng đầu.
    func find(_ action: String) -> String { "mediaFileFind.cgi?action=\(action)&object=\(id)" }
    defer {
        _ = recorderRequest(config, host: host, find("close"))
        _ = recorderRequest(config, host: host, find("destroy"))
    }

    let date = formatter("yyyy-MM-dd").string(from: day)
    let started = recorderRequest(config, host: host, find("findFile") + "&condition.Channel=\(channel)"
        + "&condition.StartTime=\(date)%2000:00:00&condition.EndTime=\(date)%2023:59:59")
    // Ngày không có bản ghi nào thì đầu ghi trả lời lỗi.
    guard started.status == 200 else { return .found([]) }

    let time = formatter("yyyy-MM-dd HH:mm:ss")
    var spans: Spans = []
    for _ in 0..<30 { // mỗi lần đầu ghi trả tối đa 100 đoạn
        let page = recorderRequest(config, host: host, find("findNextFile") + "&count=100")
        guard page.status == 200 else { break }
        var items: [Substring: (start: Int?, end: Int?)] = [:]
        for line in page.body.split(whereSeparator: \.isNewline) {
            // Dạng: items[0].StartTime=2026-01-31 07:00:00
            guard let equals = line.firstIndex(of: "="), let dot = line[..<equals].lastIndex(of: "."),
                  let moment = time.date(from: line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))
            else { continue }
            let second = min(86400, max(0, Int(moment.timeIntervalSince(day))))
            switch line[line.index(after: dot)..<equals] {
            case "StartTime": items[line[..<dot], default: (nil, nil)].start = second
            case "EndTime": items[line[..<dot], default: (nil, nil)].end = second
            default: break
            }
        }
        for item in items.values {
            if let start = item.start, let end = item.end, end > start { spans.append(start..<end) }
        }
        if items.count < 100 { break }
    }
    return .found(merged(spans))
}

/// Nối các đoạn chồng lên nhau hoặc sát nhau thành một.
private func merged(_ spans: Spans) -> Spans {
    var result: Spans = []
    for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
        if let last = result.last, span.lowerBound <= last.upperBound + 5 {
            result[result.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
        } else {
            result.append(span)
        }
    }
    return result
}

// MARK: - Tua nhanh

/// ffmpeg không gửi được dòng "Scale" để đầu ghi phát nhanh. Vì vậy ffmpeg kết nối qua trạm
/// chuyển tiếp này trên chính máy: nó chuyển nguyên mọi thứ qua lại với đầu ghi,
/// chỉ thêm "Scale: N" vào lệnh PLAY.
final class SpeedRelay {
    let port: Int
    private let listener: Int32
    private let lock = NSLock()
    private var running = true

    init?(host: String, port target: Int, speed: Int) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ready = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, size) == 0 && listen(fd, 8) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        guard ready else {
            Darwin.close(fd)
            return nil
        }
        listener = fd
        port = Int(UInt16(bigEndian: address.sin_port))
        let header = Data("Scale: \(speed).0\r\n".utf8)
        Thread.detachNewThread { [self] in serve(host: host, port: target, header: header) }
    }

    /// Ngừng nhận kết nối mới. Kết nối đang chạy tự đóng khi ffmpeg tắt.
    func stop() {
        lock.lock()
        running = false
        lock.unlock()
    }

    private var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    private func serve(host: String, port: Int, header: Data) {
        while isRunning {
            var waiter = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&waiter, 1, 250) == 1 else { continue }
            let client = accept(listener, nil, nil)
            guard client >= 0 else { continue }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            guard let server = openTCP(host: host, port: port, timeout: 5000) else {
                Darwin.close(client)
                continue
            }
            let pair = SocketPair(client, server)
            Thread.detachNewThread {
                forwardRequests(from: client, to: server, adding: header)
                pair.finish()
            }
            Thread.detachNewThread {
                forward(from: server, to: client)
                pair.finish()
            }
        }
        Darwin.close(listener)
    }
}

/// Hai đầu của một kết nối chuyển tiếp. Đầu nào ngắt thì ngắt luôn đầu kia; đóng khi cả hai chiều xong.
private final class SocketPair {
    private let sockets: (Int32, Int32)
    private let lock = NSLock()
    private var running = 2

    init(_ a: Int32, _ b: Int32) { sockets = (a, b) }

    func finish() {
        shutdown(sockets.0, SHUT_RDWR)
        shutdown(sockets.1, SHUT_RDWR)
        lock.lock()
        running -= 1
        let last = running == 0
        lock.unlock()
        if last {
            Darwin.close(sockets.0)
            Darwin.close(sockets.1)
        }
    }
}

private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        var offset = 0
        while offset < raw.count {
            let sent = send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
            if sent <= 0 { return false }
            offset += sent
        }
        return true
    }
}

private func forward(from source: Int32, to target: Int32) {
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = recv(source, &buffer, buffer.count, 0)
        if count <= 0 || !sendAll(target, Data(buffer[..<count])) { return }
    }
}

/// Chuyển các lệnh RTSP từ ffmpeg sang đầu ghi, thêm `header` vào lệnh PLAY.
private func forwardRequests(from source: Int32, to target: Int32, adding header: Data) {
    var pending = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    let blank = Data("\r\n\r\n".utf8)
    while true {
        let count = recv(source, &buffer, buffer.count, 0)
        if count <= 0 { return }
        pending.append(contentsOf: buffer[..<count])
        while !pending.isEmpty {
            let i = pending.startIndex
            if pending[i] == 0x24 { // "$": gói nhị phân (báo cáo RTCP), chuyển nguyên
                guard pending.count >= 4 else { break }
                let length = 4 + (Int(pending[i + 2]) << 8 | Int(pending[i + 3]))
                guard pending.count >= length else { break }
                guard sendAll(target, pending.prefix(length)) else { return }
                pending = Data(pending.dropFirst(length))
                continue
            }
            guard let end = pending.range(of: blank) else { break }
            let head = pending[i..<end.lowerBound]
            let text = String(decoding: head, as: UTF8.self)
            var bodyLength = 0
            for line in text.split(separator: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                bodyLength = Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0
            }
            let total = end.upperBound - i + bodyLength
            guard pending.count >= total else { break }
            var message = Data(head) + Data("\r\n".utf8)
            if text.hasPrefix("PLAY ") { message += header }
            message += Data("\r\n".utf8) + pending[end.upperBound..<(end.upperBound + bodyLength)]
            guard sendAll(target, message) else { return }
            pending = Data(pending.dropFirst(total))
        }
    }
}

// MARK: - Thanh thời gian

/// Xanh là có ghi hình, vạch đứng là chỗ đang xem. Rê chuột để xem giờ, bấm hoặc kéo để chọn giờ,
/// lăn chuột hoặc chụm hai ngón để phóng to thu nhỏ, vuốt ngang để dời.
final class TimelineView: NSView {
    static let zooms: [(seconds: Int, title: String, major: Int, minor: Int)] = [
        (86400, "24 giờ", 7200, 3600), (14400, "4 giờ", 1800, 600),
        (3600, "1 giờ", 600, 60), (900, "15 phút", 120, 30),
    ]

    var spans: Spans = [] { didSet { needsDisplay = true } }
    var position = 0 {
        didSet {
            guard position != oldValue else { return }
            follow()
            needsDisplay = true
        }
    }
    /// Từ giây này trở đi là chưa tới (khi đang xem hôm nay).
    var now: Int? { didSet { if now != oldValue { needsDisplay = true } } }
    var onPick: (Int) -> Void = { _ in }
    var onDrag: (Int) -> Void = { _ in }
    var onZoom: (Int) -> Void = { _ in }
    private(set) var zoom = 0
    /// Giây đầu tiên của đoạn đang hiện.
    private var start = 0
    private var hover: Int?
    private var dragging: Int?
    private var gesture: CGFloat = 0

    private var visible: Int { Self.zooms[zoom].seconds }
    private var bar: NSRect { NSRect(x: 0, y: 16, width: bounds.width, height: 22) }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 58) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func x(_ second: Int) -> CGFloat {
        CGFloat(second - start) / CGFloat(visible) * bounds.width
    }

    private func second(atX x: CGFloat) -> Int {
        min(86399, max(0, start + Int(x / max(1, bounds.width) * CGFloat(visible))))
    }

    private func second(at event: NSEvent) -> Int {
        second(atX: convert(event.locationInWindow, from: nil).x)
    }

    /// Đổi mức phóng to. Có `anchor` thì giữ nguyên giờ đó dưới con trỏ, không thì đưa chỗ đang xem vào giữa.
    func setZoom(_ level: Int, anchor: (second: Int, x: CGFloat)? = nil) {
        zoom = min(max(0, level), Self.zooms.count - 1)
        if let anchor {
            start = anchor.second - Int(anchor.x / max(1, bounds.width) * CGFloat(visible))
        } else {
            start = position - visible / 2
        }
        clampStart()
        onZoom(zoom)
        needsDisplay = true
    }

    private func clampStart() {
        start = min(max(0, start), 86400 - visible)
    }

    /// Chỗ đang xem chạy ra ngoài đoạn đang hiện thì dời theo, trừ khi người dùng đang rê chuột trên thanh.
    private func follow() {
        guard hover == nil, dragging == nil, position < start || position > start + visible * 19 / 20 else { return }
        start = position - visible / 2
        clampStart()
    }

    override func draw(_ dirtyRect: NSRect) {
        let bar = self.bar
        let shape = NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4)
        NSColor.quaternaryLabelColor.setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSColor.systemGreen.setFill()
        for span in spans where span.upperBound > start && span.lowerBound < start + visible {
            let left = x(span.lowerBound)
            NSRect(x: left, y: bar.minY, width: max(1, x(span.upperBound) - left), height: bar.height).fill()
        }
        if let now, now < start + visible {
            let left = max(0, x(now))
            NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
            NSRect(x: left, y: bar.minY, width: bounds.width - left, height: bar.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Vạch chia và giờ
        let scale = Self.zooms[zoom]
        let small: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        var tick = start / scale.minor * scale.minor
        while tick <= start + visible {
            let px = x(tick)
            if tick % scale.major == 0 {
                NSColor.tertiaryLabelColor.setFill()
                NSRect(x: px - 0.5, y: bar.minY - 4, width: 1, height: 4).fill()
                let text = clockText(tick, seconds: false) as NSString
                let width = text.size(withAttributes: small).width
                text.draw(at: NSPoint(x: min(max(0, px - width / 2), bounds.width - width), y: 0), withAttributes: small)
            } else {
                NSColor.quaternaryLabelColor.setFill()
                NSRect(x: px - 0.5, y: bar.minY - 2, width: 1, height: 2).fill()
            }
            tick += scale.minor
        }

        // Chỗ đang xem
        let head = dragging ?? position
        if head >= start, head <= start + visible {
            let px = x(head)
            NSColor.labelColor.setFill()
            NSRect(x: px - 1, y: bar.minY - 3, width: 2, height: bar.height + 6).fill()
            let knob = NSBezierPath()
            knob.move(to: NSPoint(x: px - 5, y: bar.maxY + 6))
            knob.line(to: NSPoint(x: px + 5, y: bar.maxY + 6))
            knob.line(to: NSPoint(x: px, y: bar.maxY))
            knob.close()
            knob.fill()
        }

        // Giờ dưới con trỏ
        if let mark = dragging ?? hover {
            let px = x(mark)
            if dragging == nil {
                NSColor.labelColor.withAlphaComponent(0.5).setFill()
                NSRect(x: px - 0.5, y: bar.minY, width: 1, height: bar.height).fill()
            }
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.windowBackgroundColor,
            ]
            let text = clockText(mark) as NSString
            let size = text.size(withAttributes: style)
            let box = NSRect(x: min(max(0, px - size.width / 2 - 6), bounds.width - size.width - 12),
                             y: bar.maxY + 4, width: size.width + 12, height: size.height + 2)
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
            text.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 1), withAttributes: style)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        hover = second(at: event)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) { drag(event) }
    override func mouseDragged(with event: NSEvent) { drag(event) }

    private func drag(_ event: NSEvent) {
        let second = second(at: event)
        dragging = second
        needsDisplay = true
        onDrag(second)
    }

    override func mouseUp(with event: NSEvent) {
        let second = second(at: event)
        dragging = nil
        hover = second
        needsDisplay = true
        onPick(second)
    }

    override func scrollWheel(with event: NSEvent) {
        let px = convert(event.locationInWindow, from: nil).x
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            // Vuốt ngang: dời đoạn đang hiện.
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 10
            start -= Int(step / max(1, bounds.width) * CGFloat(visible))
            clampStart()
        } else {
            // Lăn lên: phóng to quanh con trỏ; lăn xuống: thu nhỏ.
            let delta = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            gesture += event.hasPreciseScrollingDeltas ? delta : delta.sign == .minus ? -40 : 40
            if abs(gesture) >= 40 {
                setZoom(zoom + (gesture > 0 ? 1 : -1), anchor: (second(atX: px), px))
                gesture = 0
            }
        }
        if event.phase == .ended || event.momentumPhase == .ended { gesture = 0 }
        hover = second(atX: px)
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        gesture += event.magnification * 100
        if abs(gesture) >= 25 {
            let px = convert(event.locationInWindow, from: nil).x
            setZoom(zoom + (gesture > 0 ? 1 : -1), anchor: (second(atX: px), px))
            gesture = 0
        }
    }
}

// MARK: - Màn hình xem lại

/// Xem lại bản ghi trong ổ cứng của đầu ghi: một hay nhiều camera cùng lúc, cùng một thời điểm.
final class PlaybackView: NSView {
    var aspect: String { didSet { cameras.values.forEach { $0.aspect = aspect } } }
    /// Người dùng chọn lại các kênh muốn xem.
    var onSelect: ([Int]) -> Void = { _ in }

    private let config: Config
    private let host: String
    private let speeds = [1, 2, 4, 8]

    private let banner = NSView()
    private let bannerText = NSTextField(wrappingLabelWithString: "")
    private let fixButton = NSButton(title: "Chỉnh giờ đầu ghi", target: nil, action: nil)
    private let screen = GridView()
    private let message = NSTextField(labelWithString: "")
    private let picker = ChannelPicker()
    private let datePicker = NSDatePicker()
    private let nextDayButton = NSButton()
    private let playButton = NSButton()
    private let speedControl = NSSegmentedControl()
    private let timeField = NSTextField()
    private let timeline = TimelineView()
    private let zoomControl = NSSegmentedControl()
    private var screenBelowBanner: NSLayoutConstraint!
    private var screenAtTop: NSLayoutConstraint!

    private var cameras: [Int: CameraView] = [:]
    private var streams: [CameraStream] = []
    private var relays: [SpeedRelay] = []
    private var keyMonitor: Any?

    /// Các kênh được chọn để xem cùng lúc.
    private var selected: [Int]
    /// Đang phóng to một kênh; nil là xem các kênh đã chọn.
    private var focus: Int?
    private var spans: [Int: Spans] = [:]
    /// 0 giờ của ngày đang xem (theo giờ đầu ghi).
    private var day = Date()
    /// Chỗ đang xem, giây kể từ 0 giờ.
    private var position = 0
    private var playing = false { didSet { updatePlayButton() } }
    /// Giờ đầu ghi trừ giờ máy này, tính bằng giây.
    private var clockOffset: TimeInterval = 0
    /// Tăng mỗi lần đổi ngày hoặc dừng hẳn, để bỏ qua kết quả tìm kiếm cũ.
    private var generation = 0

    // Lần phát hiện tại
    private var startedAt = 0
    private var segmentEnd = 0
    private var playSpeed = 1
    private var frames: [Int: Int] = [:]
    private var endings: [Int: Failure] = [:]
    /// Số lần liên tiếp bị ngắt giữa chừng, để không thử lại mãi.
    private var retries = 0

    private var recorderNow: Date { Date().addingTimeInterval(clockOffset) }
    private var today: Date { Calendar.current.startOfDay(for: recorderNow) }
    private var isToday: Bool { day == today }
    private var channelsShown: [Int] { focus.map { [$0] } ?? selected }
    private var shownSpans: Spans { merged(channelsShown.flatMap { spans[$0] ?? [] }) }
    private var noRecordings: String {
        if channelsShown.count == 1 { return "Kênh \(channelsShown[0]) không có bản ghi trong ngày này" }
        if channelsShown == config.channels { return "Không có bản ghi trong ngày này" }
        return "Các kênh đã chọn không có bản ghi trong ngày này"
    }

    init(config: Config, host: String, focus: Int?) {
        self.config = config
        self.host = host
        self.focus = focus
        selected = config.visibleChannels
        aspect = config.aspect
        super.init(frame: .zero)
        buildLayout()
        showCameras()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    // MARK: Giao diện

    private func buildLayout() {
        // Dải cảnh báo đồng hồ đầu ghi sai giờ
        banner.wantsLayer = true
        banner.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.18).cgColor
        let warning = NSImageView(image: NSImage(systemSymbolName: "clock.badge.exclamationmark", accessibilityDescription: nil)!)
        warning.contentTintColor = .systemOrange
        fixButton.target = self
        fixButton.action = #selector(fixClock)
        let bannerRow = NSStackView(views: [warning, bannerText, fixButton])
        bannerRow.spacing = 10
        bannerRow.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        bannerRow.translatesAutoresizingMaskIntoConstraints = false
        bannerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        banner.addSubview(bannerRow)
        banner.isHidden = true

        screen.wantsLayer = true
        screen.layer?.backgroundColor = NSColor.black.cgColor
        message.textColor = .white
        message.font = .systemFont(ofSize: 15)
        message.alignment = .center
        message.drawsBackground = true
        message.backgroundColor = NSColor.black.withAlphaComponent(0.6)

        picker.opensUpward = true
        picker.onChange = { [unowned self] channels in
            onSelect(channels)
            show(selection: channels, focus: nil)
            window?.makeFirstResponder(self)
        }
        picker.button.toolTip = "Chọn các camera muốn xem. Phím 0: tất cả · phím 1–\(config.channels.count): phóng to từng camera"

        func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
            button.toolTip = tip
            return button
        }
        let previousDay = button("chevron.left", "Ngày trước", #selector(previousDayClicked))
        nextDayButton.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Ngày sau")
        nextDayButton.toolTip = "Ngày sau"
        nextDayButton.bezelStyle = .rounded
        nextDayButton.target = self
        nextDayButton.action = #selector(nextDayClicked)
        datePicker.datePickerStyle = .textField
        datePicker.datePickerElements = .yearMonthDay
        datePicker.presentsCalendarOverlay = true
        datePicker.locale = Locale(identifier: "vi_VN")
        datePicker.target = self
        datePicker.action = #selector(dateChosen)
        let dayGroup = NSStackView(views: [previousDay, datePicker, nextDayButton])
        dayGroup.spacing = 4

        let back = button("gobackward.10", "Lùi 10 giây (←, giữ Shift: 1 phút)", #selector(backClicked))
        let forward = button("goforward.10", "Tới 10 giây (→, giữ Shift: 1 phút)", #selector(forwardClicked))
        playButton.bezelStyle = .rounded
        playButton.target = self
        playButton.action = #selector(togglePause)
        playButton.toolTip = "Phát / tạm dừng (phím cách)"
        updatePlayButton()

        speedControl.segmentCount = speeds.count
        for (i, speed) in speeds.enumerated() {
            speedControl.setLabel("\(speed)×", forSegment: i)
            speedControl.setWidth(38, forSegment: i)
        }
        speedControl.selectedSegment = 0
        speedControl.target = self
        speedControl.action = #selector(speedChosen)
        speedControl.toolTip = "Tốc độ phát. Từ 4× trở lên đầu ghi chỉ gửi vài hình mỗi giây."

        timeField.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        timeField.alignment = .center
        timeField.placeholderString = "giờ:phút"
        timeField.toolTip = "Gõ giờ rồi bấm Enter để nhảy tới, ví dụ 14:30"
        timeField.target = self
        timeField.action = #selector(timeTyped)
        timeField.widthAnchor.constraint(equalToConstant: 96).isActive = true

        let photo = NSButton(title: "Chụp ảnh", image: NSImage(systemSymbolName: "camera", accessibilityDescription: nil)!,
                             target: self, action: #selector(takePhoto))
        photo.imagePosition = .imageLeading
        photo.toolTip = "Lưu hình đang xem vào thư mục Ảnh › KabeCam"

        let controls = NSStackView(views: [picker.button, dayGroup, back, playButton, forward, speedControl, timeField, photo])
        controls.spacing = 8
        controls.setCustomSpacing(20, after: picker.button)
        controls.setCustomSpacing(20, after: dayGroup)
        controls.setCustomSpacing(20, after: forward)
        controls.setCustomSpacing(20, after: speedControl)
        controls.setCustomSpacing(20, after: timeField)

        zoomControl.segmentCount = TimelineView.zooms.count
        for (i, zoom) in TimelineView.zooms.enumerated() { zoomControl.setLabel(zoom.title, forSegment: i) }
        zoomControl.selectedSegment = 0
        zoomControl.controlSize = .small
        zoomControl.target = self
        zoomControl.action = #selector(zoomChosen)
        zoomControl.toolTip = "Phóng to thanh thời gian. Cũng có thể lăn chuột hoặc chụm hai ngón trên thanh."
        let hint = NSTextField(labelWithString:
            "Phím cách: dừng/phát   ← →: 10 giây   Shift + ← →: 1 phút   Lăn chuột trên thanh thời gian để phóng to")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeline.onPick = { [unowned self] in jump(to: $0) }
        timeline.onDrag = { [unowned self] in timeField.stringValue = clockText($0) }
        timeline.onZoom = { [unowned self] in zoomControl.selectedSegment = $0 }

        for view in [banner, screen, message, controls, timeline, zoomControl, hint] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        screenBelowBanner = screen.topAnchor.constraint(equalTo: banner.bottomAnchor)
        screenAtTop = screen.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: topAnchor),
            banner.leadingAnchor.constraint(equalTo: leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: trailingAnchor),
            bannerRow.topAnchor.constraint(equalTo: banner.topAnchor),
            bannerRow.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            bannerRow.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            bannerRow.trailingAnchor.constraint(lessThanOrEqualTo: banner.trailingAnchor),
            screenAtTop,
            screen.leadingAnchor.constraint(equalTo: leadingAnchor),
            screen.trailingAnchor.constraint(equalTo: trailingAnchor),
            screen.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -10),
            message.centerXAnchor.constraint(equalTo: screen.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: screen.centerYAnchor),
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: timeline.topAnchor, constant: -6),
            timeline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            timeline.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            timeline.bottomAnchor.constraint(equalTo: zoomControl.topAnchor, constant: -4),
            zoomControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            zoomControl.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            hint.centerYAnchor.constraint(equalTo: zoomControl.centerYAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: zoomControl.trailingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    private func cameraView(_ channel: Int) -> CameraView {
        if let view = cameras[channel] { return view }
        let view = CameraView(name: "Kênh \(channel)")
        view.aspect = aspect
        // Bấm đúp: xem riêng camera này; bấm đúp lần nữa để về các camera đã chọn.
        view.onDoubleClick = { [unowned self] in show(selection: selected, focus: focus == nil ? channel : nil) }
        cameras[channel] = view
        return view
    }

    private func showCameras() {
        screen.subviews.forEach { $0.removeFromSuperview() }
        for channel in channelsShown { screen.addSubview(cameraView(channel)) }
        screen.needsLayout = true
        picker.set(channels: config.channels, selected: selected)
    }

    private func show(message text: String) {
        message.stringValue = text.isEmpty ? "" : "  \(text)  "
        message.isHidden = text.isEmpty
    }

    private func updatePlayButton() {
        playButton.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill",
                                   accessibilityDescription: playing ? "Tạm dừng" : "Phát")
    }

    private func updateBanner() {
        let offset = Int(clockOffset.rounded())
        let wrong = abs(offset) >= 60
        banner.isHidden = !wrong
        screenAtTop.isActive = !wrong
        screenBelowBanner.isActive = wrong
        if wrong {
            bannerText.stringValue = "Đồng hồ của đầu ghi đang \(offset > 0 ? "nhanh" : "chậm") \(durationText(abs(offset))) "
                + "so với giờ thật, nên giờ hiện trên các camera không khớp nhau."
        }
    }

    private func refreshTimeline() {
        timeline.spans = shownSpans
        timeline.now = isToday ? Int(recorderNow.timeIntervalSince(day)) : nil
        timeline.position = position
        nextDayButton.isEnabled = day < today
        datePicker.maxDate = recorderNow
        if datePicker.dateValue != day { datePicker.dateValue = day }
        if timeField.currentEditor() == nil { timeField.stringValue = clockText(position) }
    }

    private func setPosition(_ second: Int) {
        position = second
        timeline.position = second
        if isToday { timeline.now = Int(recorderNow.timeIntervalSince(day)) }
        if timeField.currentEditor() == nil { timeField.stringValue = clockText(second) }
    }

    // MARK: Bắt đầu, tìm bản ghi

    /// Gọi sau khi gắn vào cửa sổ: xem giờ đầu ghi, rồi phát từ 5 phút trước.
    func begin() {
        window?.makeFirstResponder(self)
        show(message: "Đang tìm bản ghi…")
        let (config, host) = (config, host)
        let current = generation
        DispatchQueue.global(qos: .userInitiated).async {
            let sent = Date()
            let clock = recorderClock(config, host: host)
            let received = Date()
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                if clock.status == 401 {
                    self.show(message: Failure.wrongPassword.message)
                    return
                }
                if let time = clock.time {
                    self.clockOffset = time.timeIntervalSince(sent.addingTimeInterval(received.timeIntervalSince(sent) / 2))
                }
                self.updateBanner()
                let recent = self.recorderNow.addingTimeInterval(-300)
                self.day = Calendar.current.startOfDay(for: recent)
                self.position = Int(recent.timeIntervalSince(self.day))
                self.load()
            }
        }
    }

    /// Ngừng hẳn, ví dụ khi quay về xem trực tiếp.
    func stop() {
        generation += 1
        halt()
    }

    /// Hỏi những lúc có ghi hình của ngày đang xem, cho mọi camera, rồi phát từ `position`.
    private func load() {
        halt()
        generation += 1
        let current = generation
        let (config, host, day) = (config, host, day)
        spans = [:]
        refreshTimeline()
        show(message: "Đang tìm bản ghi…")
        DispatchQueue.global(qos: .userInitiated).async {
            let results = searchAll(config, host: host, day: day)
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                if results.values.contains(where: { if case .wrongPassword = $0 { return true } else { return false } }) {
                    self.show(message: Failure.wrongPassword.message)
                    return
                }
                self.store(results)
                print("Xem lại \(formatter("yyyy-MM-dd").string(from: day)): "
                    + config.channels.map { "kênh \($0) \(self.spans[$0]?.count ?? 0) đoạn" }.joined(separator: ", "))
                if self.shownSpans.isEmpty {
                    self.show(message: self.noRecordings)
                } else {
                    self.play(from: self.position)
                }
            }
        }
    }

    private func store(_ results: [Int: Search]) {
        let elapsed = min(86400, Int(recorderNow.timeIntervalSince(day)))
        for (channel, result) in results {
            if case .found(let found) = result {
                spans[channel] = found
            } else {
                // Không hỏi được thì coi như có ghi hình cả ngày, tới thời điểm hiện tại.
                spans[channel] = elapsed > 0 ? [0..<elapsed] : []
            }
        }
        refreshTimeline()
    }

    // MARK: Phát

    /// Chọn chỗ phát: đúng giờ nếu có bản ghi; rơi vào chỗ trống thì sang đoạn kế tiếp
    /// (hoặc cuối đoạn trước, khi đang lùi); quá đoạn cuối thì xem 30 giây cuối.
    private func place(_ second: Int, backwards: Bool = false) -> (span: Range<Int>, start: Int)? {
        let second = min(max(0, second), 86399)
        let spans = shownSpans
        if let inside = spans.first(where: { $0.contains(second) }) { return (inside, second) }
        if backwards, let before = spans.last(where: { $0.upperBound <= second }) {
            return (before, max(before.lowerBound, before.upperBound - 10))
        }
        if let next = spans.first(where: { $0.lowerBound > second }) { return (next, next.lowerBound) }
        if let last = spans.last { return (last, max(last.lowerBound, last.upperBound - 30)) }
        return nil
    }

    private func play(from second: Int, backwards: Bool = false) {
        guard let (span, start) = place(second, backwards: backwards) else { return }
        halt()
        show(message: "")
        setPosition(start)
        startedAt = start
        segmentEnd = min(span.upperBound, 86399)
        frames = [:]
        endings = [:]

        // Tua nhanh: mỗi camera đi qua một trạm chuyển tiếp riêng. Không mở được thì phát tốc độ thường.
        playSpeed = speeds[max(0, speedControl.selectedSegment)]
        var targets: [(host: String, port: Int?)] = []
        for _ in channelsShown {
            guard playSpeed > 1 else { targets.append((host, nil)); continue }
            guard let relay = SpeedRelay(host: host, port: config.port, speed: playSpeed) else {
                relays.forEach { $0.stop() }
                relays = []
                playSpeed = 1
                speedControl.selectedSegment = 0
                targets = channelsShown.map { _ in (host, nil) }
                break
            }
            relays.append(relay)
            targets.append(("127.0.0.1", relay.port))
        }

        for (channel, target) in zip(channelsShown, targets) {
            let url = config.playbackURL(host: target.host, port: target.port, channel: channel,
                                         from: day.addingTimeInterval(Double(start)),
                                         to: day.addingTimeInterval(Double(segmentEnd)))
            let stream = CameraStream(channel: channel, url: url, view: cameraView(channel), speed: playSpeed,
                                      maxWidth: channelsShown.count > 1 ? 1280 : 1920, fastStart: true)
            stream.keepsPicture = true
            stream.onFrame = { [weak self] in self?.frameArrived(channel) }
            stream.onEnd = { [weak self, weak stream] failure in
                guard let self, let stream else { return }
                self.ended(stream, failure)
            }
            streams.append(stream)
            stream.start()
        }
        playing = true
    }

    private func frameArrived(_ channel: Int) {
        let count = (frames[channel] ?? 0) + 1
        frames[channel] = count
        // Lấy theo camera chạy xa nhất.
        guard count >= frames.values.max() ?? 0 else { return }
        if count > CameraStream.fps * 3 { retries = 0 }
        let second = min(segmentEnd, startedAt + count * playSpeed / CameraStream.fps)
        if second != position { setPosition(second) }
    }

    private func ended(_ stream: CameraStream, _ failure: Failure) {
        guard streams.contains(where: { $0 === stream }) else { return }
        if case .wrongPassword = failure {
            halt()
            show(message: failure.message)
            return
        }
        endings[stream.channel] = failure
        if frames[stream.channel] == nil { stream.view.show(status: "Không có bản ghi lúc này") }
        guard endings.count == streams.count else { return }

        // Tất cả camera đã dừng.
        halt()
        let finishedNormally = endings.contains { channel, failure in
            if case .ended = failure { return frames[channel] != nil } else { return false }
        }
        if finishedNormally {
            continueAfter(segmentEnd)
        } else if frames.isEmpty == false, retries < 3 {
            // Đứt giữa chừng: phát tiếp từ chỗ đang xem.
            retries += 1
            play(from: position)
        } else {
            show(message: "Không phát được lúc này. Bấm ▶ để thử lại.")
        }
    }

    /// Hết một đoạn ghi hình: sang đoạn kế tiếp. Hôm nay thì có thể đã có thêm bản ghi mới.
    private func continueAfter(_ end: Int) {
        if let next = shownSpans.first(where: { $0.lowerBound >= end }) {
            play(from: next.lowerBound)
            return
        }
        guard isToday else {
            show(message: "Hết bản ghi của ngày này")
            return
        }
        generation += 1
        let current = generation
        let (config, host, day) = (config, host, day)
        DispatchQueue.global(qos: .userInitiated).async {
            let results = searchAll(config, host: host, day: day)
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                self.store(results)
                if self.shownSpans.contains(where: { $0.upperBound > end + 5 }) {
                    self.play(from: end)
                } else {
                    self.show(message: "Đã xem tới lúc mới nhất")
                }
            }
        }
    }

    /// Dừng mọi camera, giữ lại hình cuối.
    private func halt() {
        streams.forEach { $0.stop() }
        streams = []
        relays.forEach { $0.stop() }
        relays = []
        playing = false
    }

    // MARK: Điều khiển

    private func jump(to second: Int, backwards: Bool = false) {
        guard !spans.isEmpty else { return }
        retries = 0
        if shownSpans.isEmpty {
            setPosition(second)
            show(message: "Không có bản ghi")
            return
        }
        play(from: second, backwards: backwards)
        window?.makeFirstResponder(self)
    }

    private func seek(by delta: Int) {
        jump(to: position + delta, backwards: delta < 0)
    }

    /// Đổi các camera đang hiện, rồi phát tiếp từ chỗ đang xem.
    private func show(selection: [Int], focus channel: Int?) {
        let before = channelsShown
        selected = selection
        focus = channel
        picker.set(channels: config.channels, selected: selected)
        guard channelsShown != before else { return }
        halt()
        showCameras()
        refreshTimeline()
        if spans.isEmpty { return }
        if shownSpans.isEmpty {
            show(message: noRecordings)
        } else {
            play(from: position)
        }
    }

    private func change(day newDay: Date) {
        let newDay = min(Calendar.current.startOfDay(for: newDay), today)
        guard newDay != day else { return }
        day = newDay
        retries = 0
        load()
        window?.makeFirstResponder(self)
    }

    @objc private func dateChosen() { change(day: datePicker.dateValue) }

    @objc private func previousDayClicked() {
        change(day: Calendar.current.date(byAdding: .day, value: -1, to: day)!)
    }

    @objc private func nextDayClicked() {
        change(day: Calendar.current.date(byAdding: .day, value: 1, to: day)!)
    }

    @objc private func backClicked() { seek(by: NSEvent.modifierFlags.contains(.shift) ? -60 : -10) }
    @objc private func forwardClicked() { seek(by: NSEvent.modifierFlags.contains(.shift) ? 60 : 10) }

    @objc private func togglePause() {
        if playing {
            halt()
        } else {
            jump(to: position)
        }
    }

    @objc private func speedChosen() {
        if playing { jump(to: position) }
        window?.makeFirstResponder(self)
    }

    @objc private func zoomChosen() {
        timeline.setZoom(zoomControl.selectedSegment)
        window?.makeFirstResponder(self)
    }

    @objc private func timeTyped() {
        guard let second = Self.parseTime(timeField.stringValue) else {
            NSSound.beep()
            timeField.stringValue = clockText(position)
            return
        }
        window?.makeFirstResponder(self)
        jump(to: second)
    }

    /// "14", "14:30", "14:30:15", "1430", "14h30" -> giây kể từ 0 giờ.
    static func parseTime(_ text: String) -> Int? {
        let groups = text.split(whereSeparator: { !$0.isNumber }).map(String.init)
        var numbers = groups.compactMap { Int($0) }
        if groups.count == 1, groups[0].count >= 3, groups[0].count <= 6 {
            // Gõ liền: 930, 1430, 143015
            let digits = Array(groups[0])
            let hourDigits = digits.count % 2 == 1 ? 1 : 2
            numbers = [Int(String(digits[..<hourDigits]))!]
            var rest = digits[hourDigits...]
            while !rest.isEmpty {
                numbers.append(Int(String(rest.prefix(2)))!)
                rest = rest.dropFirst(2)
            }
        }
        guard (1...3).contains(numbers.count) else { return nil }
        let hour = numbers[0]
        let minute = numbers.count > 1 ? numbers[1] : 0
        let second = numbers.count > 2 ? numbers[2] : 0
        guard hour < 24, minute < 60, second < 60 else { return nil }
        return hour * 3600 + minute * 60 + second
    }

    @objc private func takePhoto() {
        let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("KabeCam")
        let saved = savePhotos(to: folder)
        if saved.isEmpty {
            NSSound.beep()
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(saved)
        }
    }

    /// Lưu hình đang hiện của từng camera thành file JPEG, tên có kênh và giờ trên đầu ghi.
    func savePhotos(to folder: URL) -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = formatter("yyyy-MM-dd HH.mm.ss").string(from: day.addingTimeInterval(Double(position)))
        var saved: [URL] = []
        for channel in channelsShown {
            guard let image = cameras[channel]?.image, let tiff = image.tiffRepresentation,
                  let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
            else { continue }
            let file = folder.appendingPathComponent("Kênh \(channel) \(stamp).jpg")
            if (try? jpeg.write(to: file)) != nil { saved.append(file) }
        }
        return saved
    }

    // MARK: Chỉnh giờ đầu ghi

    @objc private func fixClock() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Chỉnh giờ đầu ghi?"
        alert.informativeText = "Đầu ghi sẽ được đặt theo giờ và múi giờ của máy này "
            + "(\(formatter("HH:mm:ss").string(from: Date()))) và bật tự chỉnh giờ qua Internet. "
            + "Camera nhận giờ từ đầu ghi sẽ khớp lại sau ít phút. Bản ghi đã có vẫn giữ giờ cũ."
        alert.addButton(withTitle: "Chỉnh giờ")
        alert.addButton(withTitle: "Huỷ")
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            fixButton.isEnabled = false
            bannerText.stringValue = "Đang chỉnh giờ…"
            let (config, host) = (config, host)
            DispatchQueue.global(qos: .userInitiated).async {
                let fixed = fixRecorderClock(config, host: host)
                let sent = Date()
                let clock = recorderClock(config, host: host)
                let received = Date()
                DispatchQueue.main.async {
                    self.fixButton.isEnabled = true
                    guard fixed, let time = clock.time else {
                        self.bannerText.stringValue = "Không chỉnh được giờ. Hãy chỉnh trong phần cài đặt của đầu ghi."
                        return
                    }
                    print("Đã chỉnh giờ đầu ghi")
                    self.clockOffset = time.timeIntervalSince(sent.addingTimeInterval(received.timeIntervalSince(sent) / 2))
                    self.updateBanner()
                    self.load()
                }
            }
        }
    }

    // MARK: Phím tắt

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) ?? event
            }
        } else if window == nil, let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    /// Trả về nil nếu đã xử lý phím.
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, window.attachedSheet == nil,
              !(window.firstResponder is NSText), !(window.firstResponder is NSDatePicker),
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 49: togglePause() // phím cách
        case 123: seek(by: shift ? -60 : -10) // ←
        case 124: seek(by: shift ? 60 : 10) // →
        default:
            guard let digit = event.charactersIgnoringModifiers.flatMap(Int.init) else { return event }
            if digit == 0 {
                onSelect(config.channels)
                show(selection: config.channels, focus: nil)
            } else if config.channels.contains(digit) {
                show(selection: selected, focus: digit)
            } else {
                return event
            }
        }
        return nil
    }
}

/// Tìm bản ghi cho mọi camera cùng lúc.
private func searchAll(_ config: Config, host: String, day: Date) -> [Int: Search] {
    var results: [Int: Search] = [:]
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: config.channels.count) { i in
        let channel = config.channels[i]
        let result = searchRecordings(config, host: host, channel: channel, day: day)
        lock.lock()
        results[channel] = result
        lock.unlock()
    }
    return results
}
