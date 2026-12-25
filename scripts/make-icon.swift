import AppKit

// Draws the app icon: the speedometer from the menu bar on a clay tile. Usage: make-icon <folder.iconset>
let folder = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func shadow(_ color: NSColor, blur: CGFloat, down: CGFloat) {
    let shadow = NSShadow()
    shadow.shadowColor = color
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: -down)
    shadow.set()
}

/// Keeps drawing settings such as shadows and clips inside the block.
func separate(_ work: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    work()
    NSGraphicsContext.restoreGraphicsState()
}

func draw(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let unit = CGFloat(pixels) / 1024
    let square = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let tile = NSBezierPath(roundedRect: square, xRadius: 185 * unit, yRadius: 185 * unit)

    separate {
        shadow(color(0x000000, 0.35), blur: 22 * unit, down: 10 * unit)
        color(0x6B331C).setFill()
        tile.fill()
    }
    NSGradient(colors: [color(0xD08A61), color(0xA35B37), color(0x6B331C)])!.draw(in: tile, angle: -90)
    separate {
        // Light from above, like on glass.
        tile.addClip()
        NSGradient(starting: color(0xFFE9D6, 0.34), ending: color(0xFFE9D6, 0))!
            .draw(fromCenter: NSPoint(x: 512 * unit, y: 1000 * unit), radius: 0, toCenter: NSPoint(x: 512 * unit, y: 1000 * unit), radius: 620 * unit, options: [])
        let rim = NSBezierPath(roundedRect: square.insetBy(dx: 4 * unit, dy: 4 * unit), xRadius: 181 * unit, yRadius: 181 * unit)
        rim.lineWidth = 8 * unit
        color(0xFFF0E2, 0.28).setStroke()
        rim.stroke()
    }

    // Same shape as the menu bar icon: memory outside, disk inside, open for 100 degrees at the bottom.
    // Small sizes get thicker lines, so the two arcs stay visible.
    let width = (pixels <= 32 ? 104 : 88) * unit
    for (radius, level, front) in [(CGFloat(272), CGFloat(0.72), color(0xFFF3E6)), (CGFloat(140), CGFloat(0.58), color(0xFFC79E))] {
        for (share, stroke) in [(CGFloat(1), color(0x3B1A0D, 0.38)), (level, front)] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 512 * unit, y: 478 * unit), radius: radius * unit, startAngle: 220, endAngle: 220 - 260 * share, clockwise: true)
            arc.lineWidth = width
            arc.lineCapStyle = .round
            separate {
                if share < 1 { shadow(color(0x2B1208, 0.45), blur: 26 * unit, down: 10 * unit) }
                stroke.setStroke()
                arc.stroke()
            }
        }
    }
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}
