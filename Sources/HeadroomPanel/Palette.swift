import AppKit
import SwiftUI

/// Headroom's own colors: cocoa and clay in dark mode, sand and burnt clay in light mode.
/// Each pair is (light, dark). Text and rings use the darker one on cream so they stay readable.
extension Color {
    static let panel = pair(0xEEDDC8, 0x2A1C14)
    static let card = pair(0x8A4A22, 0xFFE3CC, alpha: (0.08, 0.075))
    /// Text, less important text, and small arrows. Built from one color, so the gray tones are warm too.
    static let ink = pair(0x3A2419, 0xEFDDCB)
    static let softInk = pair(0x3A2419, 0xEFDDCB, alpha: (0.74, 0.7))
    static let faintInk = pair(0x3A2419, 0xEFDDCB, alpha: (0.45, 0.42))
    static let line = pair(0x3A2419, 0xEFDDCB, alpha: (0.12, 0.1))
    static let accent = pair(0x96431C, 0xD8976E)
    /// Filled buttons and ticked boxes. Deeper than the accent, so a large area is not bright.
    static let fill = pair(0x96431C, 0xA35B37)
    static let onAccent = pair(0xFBEFE2, 0xF8E8D8)

    static let memory = pair(0x96505A, 0xC48E82)
    static let disk = pair(0x80592F, 0xC4A07A)
    static let warning = pair(0x855A00, 0xD6A750)
    static let critical = pair(0xA8291F, 0xDB7060)

    // Icon tiles carry a white symbol, so these are the same in both modes.
    static let stone = pair(0x7A6255, 0x7A6255)
    static let terracotta = pair(0x9C5236, 0x9C5236)
    static let wine = pair(0x83434D, 0x83434D)
    static let caramel = pair(0x946639, 0x946639)
    static let olive = pair(0x70653A, 0x70653A)
    static let honey = pair(0x9A6E26, 0x9A6E26)

    private static func pair(_ light: Int, _ dark: Int, alpha: (CGFloat, CGFloat) = (1, 1)) -> Color {
        func color(_ hex: Int, _ alpha: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        let colors = (color(light, alpha.0), color(dark, alpha.1))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? colors.1 : colors.0 })
    }
}
