// Vẽ banner 320×180 hiện ở màn hình chính của Android TV.
// Chạy: swift scripts/make-tv-banner.swift <icon.png> <banner.png>
import AppKit

let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 180,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)

NSColor(deviceRed: 16 / 255, green: 38 / 255, blue: 104 / 255, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: 320, height: 180).fill()

NSImage(contentsOfFile: CommandLine.arguments[1])!.draw(in: NSRect(x: 14, y: 40, width: 100, height: 100))

("KabeCam" as NSString).draw(at: NSPoint(x: 122, y: 68), withAttributes: [
    .font: NSFont.boldSystemFont(ofSize: 38),
    .foregroundColor: NSColor.white,
])

try canvas.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
