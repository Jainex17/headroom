import AppKit
import SwiftUI

/// Quiet grays with one warm color, which marks what is selected and what a button will do.
/// Each pair is (light, dark).
extension Color {
    static let panel = pair(0xF3F1EF, 0x232120)
    static let card = pair(0x1F1C1A, 0xFFFFFF, alpha: (0.055, 0.075))
    /// Behind an icon.
    static let tile = pair(0x1F1C1A, 0xFFFFFF, alpha: (0.1, 0.13))
    /// The open tab.
    static let selection = pair(0xFFFFFF, 0x55524F)
    /// A tooltip, which lies over cards and must not look like one.
    static let tip = pair(0xFFFFFF, 0x4A4744)
    /// Text, less important text, and small arrows.
    static let ink = pair(0x1F1C1A, 0xF4F1EE)
    static let softInk = pair(0x1F1C1A, 0xF4F1EE, alpha: (0.7, 0.62))
    static let faintInk = pair(0x1F1C1A, 0xF4F1EE, alpha: (0.45, 0.4))
    static let accent = pair(0xA3481F, 0xE39A70)
    /// Filled buttons, ticked boxes and the icon of the open tab.
    static let fill = pair(0xB0532A, 0xBC5C31)
    static let onAccent = pair(0xFFFFFF, 0xFFFFFF)

    static let warning = pair(0x855000, 0xE9A95B)
    static let critical = pair(0xB3261E, 0xF08573)

    private static func pair(_ light: Int, _ dark: Int, alpha: (CGFloat, CGFloat) = (1, 1)) -> Color {
        func color(_ hex: Int, _ alpha: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        let colors = (color(light, alpha.0), color(dark, alpha.1))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? colors.1 : colors.0 })
    }
}
