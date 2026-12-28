import AppKit
import SwiftUI

/// Short movements that show where something came from. They run once after a click, never in a loop,
/// and are off when the user turned on "Reduce motion" in macOS.
@MainActor
enum Motion {
    static var isOn: Bool {
        #if DEBUG
        // To measure what the movements cost.
        if ProcessInfo.processInfo.environment["HEADROOM_STILL"] != nil { return false }
        #endif
        return !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    /// Things that move or change their size.
    static var move: Animation? { isOn ? .snappy(duration: 0.26, extraBounce: 0.04) : nil }
    /// Answers to a press.
    static var press: Animation? { isOn ? .snappy(duration: 0.16) : nil }
    /// Things that only appear.
    static var fade: Animation? { isOn ? .easeOut(duration: 0.14) : nil }
}

/// Gives in a little under the pointer.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && Motion.isOn ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension View {
    /// A list that scrolls inside its own round frame, so its rows never touch what is above or below.
    func listArea(gap: CGFloat = 12) -> some View {
        clipShape(.rect(cornerRadius: 18)).padding(.horizontal, 14).padding(.top, gap)
    }

    /// The new page rises a little into its place. The old one leaves at once, so the two never lie over each other.
    func pageChange() -> some View { modifier(PageChange()) }
}

/// Not a transition, because a transition keeps the old page until the movement ends.
private struct PageChange: ViewModifier {
    @State private var arrived = !Motion.isOn

    func body(content: Content) -> some View {
        content
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived ? 0 : 6)
            .onAppear { withAnimation(Motion.move) { arrived = true } }
    }
}
