import AppKit

// Keep the radar legible at Finder and Spotlight sizes as well as in the Dock.
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}
func shadow(_ radius: CGFloat, _ y: CGFloat, opacity: CGFloat = 0.23) {
    let s = NSShadow()
    s.shadowOffset = NSSize(width: 0, height: y)
    s.shadowBlurRadius = radius
    s.shadowColor = NSColor.black.withAlphaComponent(opacity)
    s.set()
}
func tile() -> NSBezierPath {
    let shape = NSBezierPath()
    shape.move(to: NSPoint(x: 512, y: 924))
    shape.curve(to: NSPoint(x: 924, y: 512), controlPoint1: NSPoint(x: 900, y: 924), controlPoint2: NSPoint(x: 924, y: 900))
    shape.curve(to: NSPoint(x: 512, y: 100), controlPoint1: NSPoint(x: 924, y: 124), controlPoint2: NSPoint(x: 900, y: 100))
    shape.curve(to: NSPoint(x: 100, y: 512), controlPoint1: NSPoint(x: 124, y: 100), controlPoint2: NSPoint(x: 100, y: 124))
    shape.curve(to: NSPoint(x: 512, y: 924), controlPoint1: NSPoint(x: 100, y: 900), controlPoint2: NSPoint(x: 124, y: 924))
    shape.close()
    return shape
}
func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let c = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = c
    let scale = CGFloat(pixels) / 1024
    c.cgContext.scaleBy(x: scale, y: scale)
    let base = tile()
    NSGraphicsContext.saveGraphicsState()
    shadow(30 * scale, -18 * scale, opacity: 0.31)
    color(0, 92, 87).setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(35, 205, 181), color(0, 135, 129), color(0, 65, 81)])!.draw(in: base, angle: -65)
    base.addClip()
    if pixels >= 64 {
        base.lineWidth = 9
        NSColor.white.withAlphaComponent(0.22).setStroke()
        base.stroke()
    }

    let center = NSPoint(x: 512, y: 512)
    let radius: CGFloat = 308
    let small = pixels <= 32
    func circle(_ point: NSPoint, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
    }
    let face = circle(center, radius: radius)
    NSGraphicsContext.saveGraphicsState()
    shadow(20 * scale, -9 * scale, opacity: 0.18)
    color(0, 119, 108).setFill()
    face.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(5, 148, 130), color(0, 78, 86)])!.draw(in: face, angle: -80)

    // The fading arc follows the bright leading edge of the sweep.
    NSGraphicsContext.saveGraphicsState()
    face.addClip()
    let mint = [color(105, 255, 205, 0.95), color(59, 245, 199, 0.42),
                color(42, 231, 199, 0), color(42, 231, 199, 0)].map(\.cgColor)
    let sweep = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: mint as CFArray, locations: [0, 0.114, 0.308, 1])!
    CGContextDrawConicGradient(c.cgContext, sweep, center, .pi / 4)
    NSGraphicsContext.restoreGraphicsState()

    let inner = circle(center, radius: 151)
    inner.lineWidth = pixels == 16 ? 46 : (small ? 31 : 23)
    color(191, 255, 236, 0.66).setStroke()
    inner.stroke()
    face.lineWidth = pixels == 16 ? 64 : (small ? 47 : 36)
    color(226, 255, 249, 0.96).setStroke()
    face.stroke()

    let ray = NSBezierPath()
    ray.move(to: center)
    let reach = radius / sqrt(2.0)
    ray.line(to: NSPoint(x: center.x + reach, y: center.y + reach))
    ray.lineWidth = pixels == 16 ? 76 : (small ? 52 : 42)
    ray.lineCapStyle = .round
    NSGraphicsContext.saveGraphicsState()
    shadow(9 * scale, -4 * scale, opacity: 0.2)
    NSColor.white.setStroke()
    ray.stroke()
    NSColor.white.setFill()
    circle(center, radius: small ? 60 : 49).fill()
    NSGraphicsContext.restoreGraphicsState()

    let signal = NSPoint(x: 367, y: 677)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = color(202, 255, 137, 0.94)
    glow.shadowOffset = .zero
    glow.shadowBlurRadius = 35 * scale
    glow.set()
    color(228, 255, 144).setFill()
    circle(signal, radius: pixels == 16 ? 68 : (small ? 52 : 44)).fill()
    NSGraphicsContext.restoreGraphicsState()
    if !small {
        color(170, 255, 235).setFill()
        circle(NSPoint(x: 673, y: 358), radius: 29).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 1 ? "" : "@2x"
        try draw(size * multiplier).write(to: output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
