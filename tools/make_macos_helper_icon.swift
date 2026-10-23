// Vector-drawn macOS app icon for the standalone AI polishing helper.
// Usage: swift tools/make_macos_helper_icon.swift <output-directory>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconset = output.appendingPathComponent("NaturalKana.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func sparkle(center: NSPoint, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: center.x, y: center.y + radius))
    path.curve(to: NSPoint(x: center.x + radius, y: center.y),
               controlPoint1: NSPoint(x: center.x + radius * 0.19, y: center.y + radius * 0.20),
               controlPoint2: NSPoint(x: center.x + radius * 0.20, y: center.y + radius * 0.19))
    path.curve(to: NSPoint(x: center.x, y: center.y - radius),
               controlPoint1: NSPoint(x: center.x + radius * 0.20, y: center.y - radius * 0.19),
               controlPoint2: NSPoint(x: center.x + radius * 0.19, y: center.y - radius * 0.20))
    path.curve(to: NSPoint(x: center.x - radius, y: center.y),
               controlPoint1: NSPoint(x: center.x - radius * 0.19, y: center.y - radius * 0.20),
               controlPoint2: NSPoint(x: center.x - radius * 0.20, y: center.y - radius * 0.19))
    path.curve(to: NSPoint(x: center.x, y: center.y + radius),
               controlPoint1: NSPoint(x: center.x - radius * 0.20, y: center.y + radius * 0.19),
               controlPoint2: NSPoint(x: center.x - radius * 0.19, y: center.y + radius * 0.20))
    path.close()
    return path
}

func render(pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

    let tile = NSBezierPath(roundedRect: NSRect(x: 94, y: 94, width: 836, height: 836), xRadius: 188, yRadius: 188)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0.09, 0.06, 0.24, 0.23)
    shadow.shadowBlurRadius = 25
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0.33, 0.29, 0.75).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0.20, 0.16, 0.45), color(0.39, 0.33, 0.83), color(0.57, 0.52, 0.99)])!
        .draw(in: tile, angle: 55)
    color(1, 1, 1, 0.18).setStroke()
    tile.lineWidth = 2
    tile.stroke()

    let bubble = NSBezierPath(roundedRect: NSRect(x: 236, y: 316, width: 548, height: 416), xRadius: 112, yRadius: 112)
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: 294, y: 376))
    tail.curve(to: NSPoint(x: 257, y: 246), controlPoint1: NSPoint(x: 291, y: 314), controlPoint2: NSPoint(x: 280, y: 279))
    tail.curve(to: NSPoint(x: 439, y: 331), controlPoint1: NSPoint(x: 330, y: 256), controlPoint2: NSPoint(x: 386, y: 289))
    tail.close()
    bubble.append(tail)
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowColor = color(0.10, 0.07, 0.30, 0.24)
    shadow.shadowBlurRadius = 22
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0.985, 0.98, 1).setFill()
    bubble.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Quiet, language-neutral text strokes stay legible at Finder's smallest sizes.
    color(0.37, 0.31, 0.74).setStroke()
    for (y, end) in [(CGFloat(580), CGFloat(608)), (CGFloat(474), CGFloat(543))] {
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 347, y: y))
        line.line(to: NSPoint(x: end, y: y))
        line.lineWidth = 43
        line.lineCapStyle = .round
        line.stroke()
    }

    // Warm four-point light: a small edit that makes the sentence shine.
    let star = sparkle(center: NSPoint(x: 737, y: 730), radius: 111)
    NSGradient(starting: color(1, 0.75, 0.45), ending: color(1, 0.94, 0.75))!
        .draw(in: star, angle: 70)
    color(1, 0.96, 0.83).setFill()
    sparkle(center: NSPoint(x: 835, y: 592), radius: 27).fill()

    NSGraphicsContext.restoreGraphicsState()
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let slots: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
]
for (pixels, name) in slots {
    try render(pixels: pixels).write(to: iconset.appendingPathComponent(name))
}
try render(pixels: 1024).write(to: output.appendingPathComponent("NaturalKana-icon.png"))
print(iconset.path)
