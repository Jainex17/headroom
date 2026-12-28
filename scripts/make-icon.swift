import AppKit

// Draws the app icon: Buddy from the menu bar in its room. Usage: make-icon <folder.iconset>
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
        color(0x1B1918).setFill()
        tile.fill()
    }
    NSGradient(colors: [color(0x514C49), color(0x322F2D), color(0x1B1918)])!.draw(in: tile, angle: -90)
    separate {
        // Light from above, like on glass.
        tile.addClip()
        NSGradient(starting: color(0xFFFFFF, 0.14), ending: color(0xFFFFFF, 0))!
            .draw(fromCenter: NSPoint(x: 512 * unit, y: 1000 * unit), radius: 0, toCenter: NSPoint(x: 512 * unit, y: 1000 * unit), radius: 620 * unit, options: [])
        let rim = NSBezierPath(roundedRect: square.insetBy(dx: 4 * unit, dy: 4 * unit), xRadius: 181 * unit, yRadius: 181 * unit)
        rim.lineWidth = 8 * unit
        color(0xFFFFFF, 0.2).setStroke()
        rim.stroke()
    }

    // Coordinates go from 0 to 100 inside the tile, with zero at the bottom.
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: square.minX + square.width * x / 100, y: square.minY + square.height * y / 100) }
    func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSBezierPath {
        let corner = point(x - width / 2, y - height / 2)
        return NSBezierPath(ovalIn: NSRect(x: corner.x, y: corner.y, width: square.width * width / 100, height: square.height * height / 100))
    }
    let dark = color(0x2A1C15), small = pixels <= 32
    separate {
        tile.addClip()
        let body = NSBezierPath(
            roundedRect: NSRect(x: square.minX, y: square.minY - square.height * 0.4, width: square.width, height: square.height * 1.03),
            xRadius: square.width * 0.24, yRadius: square.width * 0.24)
        separate {
            shadow(color(0x000000, 0.45), blur: 40 * unit, down: -8 * unit)
            color(0xD9693A).setFill()
            body.fill()
        }
        separate {
            body.addClip()
            NSGradient(starting: color(0xF7A06B), ending: color(0xC9552A))!.draw(in: NSRect(x: square.minX, y: square.minY, width: square.width, height: square.height * 0.63), angle: -90)
            // A thin light edge on top of the head.
            body.lineWidth = 10 * unit
            color(0xFFFFFF, 0.3).setStroke()
            body.stroke()
        }
        // Small sizes get larger eyes and no smile, so the face stays clear.
        for side in [CGFloat(-1), 1] {
            let x = 50 + side * 15.5
            dark.setFill()
            oval(x, small ? 34 : 39, small ? 17 : 13, small ? 24 : 18).fill()
            if !small {
                color(0xFFFFFF, 0.95).setFill()
                oval(x + 2, 42.8, 4.4, 4.8).fill()
            }
        }
        if !small {
            let smile = NSBezierPath()
            smile.move(to: point(43.5, 25))
            smile.curve(to: point(56.5, 25), controlPoint1: point(46.5, 19.5), controlPoint2: point(53.5, 19.5))
            smile.lineWidth = 28 * unit
            smile.lineCapStyle = .round
            dark.setStroke()
            smile.stroke()
        }
    }
    return bitmap.representation(using: .png, properties: [:])!
}

// Without the largest one, 1024 pixels, which takes over half of the space. Finder shows the app at 512 pixels at most.
for size in [16, 32, 128, 256] {
    try draw(size).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}
