// Draws the app icon (logo A on the soft gradient) and writes AppIcon.iconset next to this script.
// Usage: swift scripts/make-icon.swift && iconutil -c icns scripts/AppIcon.iconset -o scripts/AppIcon.icns
import AppKit

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func icon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let side = CGFloat(pixels)
    // The tile leaves the margin macOS icons have, with the usual rounded corners.
    let tile = CGRect(x: side * 0.1, y: side * 0.1, width: side * 0.8, height: side * 0.8)
    context.addPath(CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil))
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0xC7E5BB), color(0xF4FBCF), color(0xFBF3EC), color(0xFDDDD7)] as CFArray,
                              locations: [0, 0.38, 0.7, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    let u = tile.width / 100
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: tile.minX + x * u, y: tile.minY + (100 - y - h) * u, width: w * u, height: h * u)
    }
    context.addPath(CGPath(roundedRect: rect(11, 27, 78, 46), cornerWidth: 23 * u, cornerHeight: 23 * u, transform: nil))
    context.setStrokeColor(color(0x399E8E))
    context.setLineWidth(13 * u)
    context.setLineDash(phase: 0, lengths: [2.3 * u, 3.1 * u])
    context.strokePath()
    context.addPath(CGPath(roundedRect: rect(37, 43, 26, 14), cornerWidth: 7 * u, cornerHeight: 7 * u, transform: nil))
    context.setFillColor(color(0x111111))
    context.fillPath()
    return rep.representation(using: .png, properties: [:])!
}

let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try icon(pixels: points * scale).write(to: directory.appendingPathComponent(name))
}
