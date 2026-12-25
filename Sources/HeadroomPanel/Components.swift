import AppKit
import SwiftUI

// The look follows Apple's Human Interface Guidelines: rounded groups of rows, 13 point text,
// one filled button per screen, and details one click away.

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).background(Color.card, in: .rect(cornerRadius: 18))
    }
}

extension View {
    /// Apple's Liquid Glass for controls and messages. Lists stay solid, so their text is easy to read.
    /// Before macOS 26 it is a plain fill.
    @ViewBuilder func glass(_ shape: some Shape, tint: Color? = nil, fallback: Color = .card) -> some View {
        if #available(macOS 26, *) {
            // Glass drops its own tint while another app is in front, so the color lies on top of it.
            background(tint ?? .clear, in: shape).glassEffect(.regular, in: shape)
        } else {
            background(tint ?? fallback, in: shape)
        }
    }
}

struct SectionTitle: View {
    let title: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Color.softInk)
            Spacer()
            if let button { Button(button, action: action).buttonStyle(.plain).foregroundStyle(.tint) }
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

/// A group of rows. With one line of text per row they need no lines between them.
struct Rows<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Content

    init(_ items: [Item], @ViewBuilder row: @escaping (Item) -> Content) {
        self.items = items
        self.row = row
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in VStack(spacing: 0) { row(item) } }
        }
    }
}

struct Row<Icon: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var warns = false
    /// Puts the subtitle next to the title.
    var inline = false
    var action: (() -> Void)?
    @ViewBuilder let icon: Icon
    /// Gets true while the pointer is over the row.
    @ViewBuilder let trailing: (Bool) -> Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(minWidth: 26, minHeight: 26)
            let layout = inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
            layout {
                Text(title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(warns ? Color.warning : .softInk).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing(hovering).foregroundStyle(Color.softInk).monospacedDigit().layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: inline ? 40 : 44)
        .background(.primary.opacity(hovering && action != nil ? 0.05 : 0), in: .rect(cornerRadius: 14))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { action?() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(action == nil ? [] : .isButton)
        .accessibilityAction { action?() }
    }
}

struct Chevron: View {
    var open: Bool?
    var body: some View {
        Image(systemName: open == nil ? "chevron.right" : open == true ? "chevron.up" : "chevron.down")
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.faintInk).frame(width: 10)
    }
}

/// A symbol where there is no app icon. Gray, so the icons of real apps are easy to spot.
struct IconTile: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.ink.opacity(0.85))
            .frame(width: 24, height: 24)
            .background(Color.tile, in: .rect(cornerRadius: 6.5))
    }
}

/// Between the numbers and the list. The tabs share the full width with the settings button.
struct TabBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach([Screen.memory, .cpu, .storage, .cleanup], id: \.self) { screen in
                    let on = model.screen == screen
                    Button { model.screen = screen } label: {
                        Text(screen.rawValue)
                            .fontWeight(.medium)
                            .foregroundStyle(on ? Color.ink : .softInk)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background { if on { selection(.rect(cornerRadius: 7)) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.card, in: .rect(cornerRadius: 9))
            let on = model.screen == .settings
            Button { model.screen = .settings } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.ink : .softInk)
                    .frame(width: 30, height: 30)
                    .background { if on { selection(.circle) } }
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help("Settings")
            .accessibilityLabel("Settings")
            .accessibilityAddTraits(on ? .isSelected : [])
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
    }

    private func selection(_ shape: some Shape) -> some View {
        shape.fill(Color.selection).shadow(color: .black.opacity(0.18), radius: 1, y: 1)
    }
}

struct PillStyle: ButtonStyle {
    var filled = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(filled ? .semibold : .medium)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(filled && enabled ? AnyShapeStyle(Color.onAccent) : AnyShapeStyle(enabled ? Color.ink : .softInk))
            .glass(.capsule, tint: filled && enabled ? .fill.opacity(0.88) : nil)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}

/// A quiet button inside a row.
struct SmallStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Color.ink.opacity(configuration.isPressed ? 0.2 : 0.11), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Always in the accent color. The system one turns gray when another app is in front.
struct CheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 16))
                .foregroundStyle(configuration.isOn ? AnyShapeStyle(Color.fill) : AnyShapeStyle(Color.softInk))
                .frame(width: 22, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "Selected" : "Not selected")
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.softInk)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct CheckLine: View {
    let text: String
    var symbol = "checkmark"
    var color = Color.accent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color).frame(width: 14)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AppIcon: View {
    let path: String
    private let size: CGFloat = 26
    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View { Image(nsImage: icon) }

    /// App icons come with versions up to 1024 pixels. Keep only a copy at the size on screen.
    @MainActor private var icon: NSImage {
        if let known = Self.cache[path] { return known }
        let small = NSImage(size: NSSize(width: size, height: size))
        let pixels = Int(size) * 2
        if let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSWorkspace.shared.icon(forFile: path).draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            NSGraphicsContext.restoreGraphicsState()
            bitmap.size = small.size
            small.addRepresentation(bitmap)
        }
        Self.cache[path] = small
        return small
    }
}
