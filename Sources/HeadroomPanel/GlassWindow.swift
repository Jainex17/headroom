import AppKit
import SwiftUI

/// A round window that floats over other apps without taking their place in front.
final class GlassWindow: NSPanel {
    private static let cornerRadius: CGFloat = 22
    override var canBecomeKey: Bool { true }

    init(size: NSSize, content view: some View) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let content = NSHostingView(rootView: view)
        content.sizingOptions = []
        content.autoresizingMask = [.width, .height]
        let background: NSView
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = content
            background = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.state = .active
            blur.addSubview(content)
            background = blur
        }
        // Clips to the round shape. Without this the shadow of the window is square.
        let shape = NSView()
        shape.wantsLayer = true
        shape.layer?.cornerRadius = Self.cornerRadius
        shape.layer?.cornerCurve = .continuous
        shape.layer?.masksToBounds = true
        contentView = shape
        background.frame = shape.bounds
        background.autoresizingMask = [.width, .height]
        shape.addSubview(background)
        content.frame = background.bounds
        hasShadow = true
    }
}
