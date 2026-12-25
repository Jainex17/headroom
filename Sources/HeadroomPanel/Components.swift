import AppKit
import SwiftUI

// The look follows Apple's Human Interface Guidelines: rounded groups of rows, 13 point text,
// one filled button per screen, and details one click away.

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).background(Color.card, in: .rect(cornerRadius: 12))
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

/// A group of rows with thin lines between them.
struct Rows<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let inset: CGFloat
    @ViewBuilder let row: (Item) -> Content

    init(_ items: [Item], inset: CGFloat = 46, @ViewBuilder row: @escaping (Item) -> Content) {
        self.items = items
        self.inset = inset
        self.row = row
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                VStack(spacing: 0) {
                    if item.id != items.first?.id { RowLine(inset: inset) }
                    row(item)
                }
            }
        }
    }
}

struct RowLine: View {
    var inset: CGFloat = 46
    var body: some View { Color.line.frame(height: 1).padding(.leading, inset).padding(.trailing, 10) }
}

struct Row<Icon: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var warns = false
    var action: (() -> Void)?
    @ViewBuilder let icon: Icon
    /// Gets true while the pointer is over the row.
    @ViewBuilder let trailing: (Bool) -> Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(minWidth: 26, minHeight: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).truncationMode(.middle)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(warns ? AnyShapeStyle(Color.warning) : AnyShapeStyle(Color.softInk)).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing(hovering).foregroundStyle(Color.softInk).monospacedDigit().layoutPriority(1)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(.primary.opacity(hovering && action != nil ? 0.05 : 0), in: .rect(cornerRadius: 12))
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

struct IconTile: View {
    let symbol: String
    let color: Color
    private let size: CGFloat = 26

    init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.27))
    }
}

struct Ring: View {
    let fraction: Double
    let color: Color
    let symbol: String

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 5)
            Circle().trim(from: 0, to: min(1, max(0.02, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}

/// The tabs share the full width with the settings button.
struct TabBar: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach([Screen.memory, .storage, .cleanup], id: \.self) { screen in
                    let on = model.screen == screen
                    Button { model.screen = screen } label: {
                        Text(screen.rawValue)
                            .fontWeight(on ? .semibold : .medium)
                            .foregroundStyle(on ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.softInk))
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(Color.accent.opacity(on ? 0.16 : 0), in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
            .glass(.capsule)
            let on = model.screen == .settings
            Button { model.screen = .settings } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).foregroundStyle(on ? AnyShapeStyle(Color.accent) : AnyShapeStyle(Color.softInk))
                    .frame(width: 32, height: 32)
                    .background(Color.accent.opacity(on ? 0.16 : 0), in: .circle)
                    .glass(.circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }
}

/// The top of every tab: a ring, one large number and one plain sentence.
struct Summary<Trailing: View>: View {
    let ring: Ring
    let value: String
    let caption: String
    let status: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            ring
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit()
                    Text(caption).foregroundStyle(Color.softInk)
                }
                Text(status).font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing
        }
        .padding(12)
        .card()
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
