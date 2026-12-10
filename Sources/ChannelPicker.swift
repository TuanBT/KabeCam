import AppKit

/// Nút chọn kênh: bấm để mở bảng đánh dấu, chọn được nhiều camera cùng lúc.
final class ChannelPicker: NSObject {
    let button = NSButton(title: "", target: nil, action: nil)
    /// Gọi mỗi khi người dùng bấm vào bảng. Danh sách theo thứ tự kênh, luôn có ít nhất một kênh.
    var onChange: ([Int]) -> Void = { _ in }
    /// Bảng mở lên trên, dùng khi nút nằm sát đáy cửa sổ.
    var opensUpward = false

    private var channels: [Int] = []
    private var selected: [Int] = []
    private let popover = NSPopover()
    private let allBox = NSButton(checkboxWithTitle: "Tất cả camera", target: nil, action: nil)
    private var boxes: [NSButton] = []
    private var width: NSLayoutConstraint!

    /// Chỉ hiện biểu tượng, dùng khi cửa sổ hẹp.
    var compact = false {
        didSet {
            button.imagePosition = compact ? .imageOnly : .imageLeading
            width.isActive = !compact
        }
    }

    override init() {
        super.init()
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.target = self
        button.action = #selector(togglePopover)
        button.toolTip = "Chọn các camera muốn xem (chọn được nhiều camera)"
        width = button.widthAnchor.constraint(equalToConstant: 132)
        width.isActive = true
        allBox.target = self
        allBox.action = #selector(allClicked)
        popover.behavior = .transient
    }

    func set(channels: [Int], selected: [Int]) {
        if channels != self.channels {
            self.channels = channels
            buildList()
        }
        self.selected = channels.filter(selected.contains)
        refresh()
    }

    func close() { popover.close() }

    private func buildList() {
        boxes = channels.map { channel in
            let box = NSButton(checkboxWithTitle: "Kênh \(channel)", target: self, action: #selector(boxClicked(_:)))
            box.tag = channel
            return box
        }
        // Nhiều kênh thì chia cột cho bảng không quá cao.
        let columns = stride(from: 0, to: boxes.count, by: 8).map { start -> NSStackView in
            let column = NSStackView(views: Array(boxes[start..<min(start + 8, boxes.count)]))
            column.orientation = .vertical
            column.alignment = .leading
            return column
        }
        let grid = NSStackView(views: columns)
        grid.alignment = .top
        grid.spacing = 16
        let line = NSBox()
        line.boxType = .separator
        let list = NSStackView(views: [allBox, line, grid])
        list.orientation = .vertical
        list.alignment = .leading
        list.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        line.widthAnchor.constraint(equalTo: allBox.widthAnchor).isActive = true
        let controller = NSViewController()
        controller.view = list
        controller.preferredContentSize = list.fittingSize
        popover.contentViewController = controller
    }

    private func refresh() {
        let all = selected == channels
        allBox.state = all ? .on : .off
        for box in boxes {
            let on = selected.contains(box.tag)
            box.state = on ? .on : .off
            // Phải còn ít nhất một camera.
            box.isEnabled = !(on && selected.count == 1)
        }
        if all {
            button.title = "Tất cả kênh"
        } else if selected.count <= 3 {
            button.title = "Kênh " + selected.map(String.init).joined(separator: ", ")
        } else {
            button.title = "\(selected.count) kênh"
        }
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.close()
        } else {
            // Trong toạ độ của nút, maxY là cạnh dưới.
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: opensUpward ? .minY : .maxY)
        }
    }

    @objc private func boxClicked(_ box: NSButton) {
        var next = Set(selected)
        if box.state == .on { next.insert(box.tag) } else { next.remove(box.tag) }
        choose(channels.filter(next.contains))
    }

    @objc private func allClicked() { choose(channels) }

    private func choose(_ list: [Int]) {
        if !list.isEmpty { selected = list }
        refresh()
        if !list.isEmpty { onChange(list) }
    }
}
