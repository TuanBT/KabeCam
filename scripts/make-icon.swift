// Vẽ icon KabeCam ra file PNG 1024×1024: camera dome gắn trần, cùng hình với icon trên thanh menu.
// Chạy: swift scripts/make-icon.swift <file.png>
import AppKit

let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(deviceRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

// Nền bo góc theo khung icon của macOS
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGradient(starting: rgb(48, 140, 255), ending: rgb(16, 38, 104))!.draw(in: tile, angle: -90)

// Camera dùng đúng toạ độ của menuBarIcon() trong Sources/main.swift (khung 18×18), phóng to vào giữa nền.
let scale: CGFloat = 39
func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: 512 + (x - 9) * scale, y: 512 + (y - 9.1) * scale)
}

func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: NSColor) {
    let center = point(x, y)
    let r = radius * scale
    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
}

// Đế gắn trần và vòm kính
let body = NSBezierPath(roundedRect: NSRect(origin: point(1, 11.8), size: NSSize(width: 16 * scale, height: 3 * scale)),
                        xRadius: 1.2 * scale, yRadius: 1.2 * scale)
let dome = NSBezierPath()
dome.appendArc(withCenter: point(9, 10.6), radius: 7.2 * scale, startAngle: 180, endAngle: 360)
dome.close()
body.append(dome)

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = rgb(0, 10, 40, 0.35)
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.shadowBlurRadius = 28
shadow.set()
rgb(255, 255, 255).setFill()
body.fill()
NSGraphicsContext.restoreGraphicsState()

// Ống kính
circle(9, 7.2, 2.8, rgb(14, 22, 48))
circle(9, 7.2, 1.5, rgb(48, 120, 230))
circle(9.5, 7.7, 0.45, rgb(255, 255, 255, 0.9))

try canvas.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
