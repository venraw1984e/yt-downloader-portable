import Cocoa

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make_icon <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let specs: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

func renderIcon(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let margin = s * 0.08
    let rect = NSRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let radius = s * 0.22
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // Sleek crimson-coral gradient
    let grad = NSGradient(
        starting: NSColor(calibratedRed: 0.92, green: 0.16, blue: 0.22, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.72, green: 0.07, blue: 0.14, alpha: 1.0)
    )!
    grad.draw(in: bgPath, angle: -90)

    // Subtle inner highlight border
    NSColor(white: 1.0, alpha: 0.18).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.015)
    bgPath.stroke()

    // Crisp white download arrow + base tray
    NSColor.white.setFill()
    NSColor.white.setStroke()

    let cx = s * 0.5
    let arrowTop = s * 0.74
    let arrowNeck = s * 0.44
    let arrowTip = s * 0.28
    let stemW = s * 0.14
    let headHalfW = s * 0.21

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: cx - stemW / 2, y: arrowTop))
    arrow.line(to: NSPoint(x: cx + stemW / 2, y: arrowTop))
    arrow.line(to: NSPoint(x: cx + stemW / 2, y: arrowNeck))
    arrow.line(to: NSPoint(x: cx + headHalfW, y: arrowNeck))
    arrow.line(to: NSPoint(x: cx, y: arrowTip))
    arrow.line(to: NSPoint(x: cx - headHalfW, y: arrowNeck))
    arrow.line(to: NSPoint(x: cx - stemW / 2, y: arrowNeck))
    arrow.close()
    arrow.fill()

    // Base tray bar
    let trayRect = NSRect(x: s * 0.26, y: s * 0.19, width: s * 0.48, height: max(2.0, s * 0.065))
    let trayPath = NSBezierPath(roundedRect: trayRect, xRadius: trayRect.height / 2, yRadius: trayRect.height / 2)
    trayPath.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (px, filename) in specs {
    let data = renderIcon(px: px)
    try data.write(to: iconsetURL.appendingPathComponent(filename))
}
