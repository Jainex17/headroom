import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The pages of the welcome window. It is large and always dark, so each page has room for one clear thing.
/// The look is Headroom's own: Buddy's room as rings and round keys. Soft light sits only behind the main thing of a page,
/// which is Buddy or the keys. No control glows, and no key or button has a colored edge.
struct WelcomeScreen: View {
    static let size = NSSize(width: 900, height: 580)
    let model: WelcomeModel

    var body: some View {
        let centered = model.page == .hello || model.page == .done
        ZStack {
            Backdrop(warm: centered)
            page.id(model.page).transition(.opacity)
            VStack(spacing: 0) {
                HStack {
                    Button { model.close() } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Stage.soft)
                            .frame(width: 26, height: 26).background(.white.opacity(0.08), in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help("Close")
                    .accessibilityLabel("Close")
                    Spacer()
                }
                Spacer()
                Steps(model: model, centered: centered)
            }
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .font(.system(size: 13))
        .foregroundStyle(Stage.ink)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: model.page)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .hello: Hello(model: model)
        case .shortcut: ShortcutPage(model: model)
        case .permissions:
            Sheet(badge: "Permissions", title: "Give Headroom what it needs", text: "macOS asks you about each one. Headroom makes no network calls, so nothing leaves your Mac.") {
                Line(symbol: "accessibility", colors: [0x4AA3FF, 0x1E6FE0], title: "Accessibility", text: "Paste into apps and expand snippets.", note: model.canPaste ? nil : "Needed to paste") {
                    Grant(on: model.canPaste) { model.askToPaste() }
                }
                Hairline()
                Line(symbol: "internaldrive.fill", colors: [0x9A9A9F, 0x5E5E63], title: "Full Disk Access", text: "See private folders in the disk scan.", note: model.hasFullDiskAccess ? nil : "Optional") {
                    Grant(on: model.hasFullDiskAccess) { model.askForFullDiskAccess() }
                }
                Hairline()
                Line(symbol: "power", colors: [0x4CD07D, 0x24A152], title: "Open at login", text: "Headroom is there when you need it.") {
                    Switch(label: "Open at login", isOn: Binding { model.opensAtLogin } set: { model.setOpensAtLogin($0) })
                }
            }
        case .features: Features(model: model, settings: model.settings)
        case .done: Done(model: model)
        }
    }
}

/// A fully round shape. A stroked `Capsule` leaves small ticks where its straight sides meet the round ends.
private let pill = RoundedRectangle(cornerRadius: 100, style: .circular)

/// The colors of the stage. They do not follow the light look of macOS.
private enum Stage {
    static let base = Color(red: 0.043, green: 0.039, blue: 0.037)
    static let ink = Color.white.opacity(0.95)
    static let soft = Color.white.opacity(0.58)
    static let faint = Color.white.opacity(0.36)
    static let line = Color.white.opacity(0.09)
    /// The one color: `warm` for small text and symbols, `fill` for the main button, the switches and the soft light.
    static let warm = hex(0xEFA57A)
    static let fill = hex(0xC25F33)
    /// Text and the knob of a switch on `fill`.
    static let onFill = Color.white
    static let warning = hex(0xE9A95B)

    static func hex(_ value: Int) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// A plain dark wall. The first and the last page show the walls of Buddy's room from the menu bar icon, as rings around Buddy.
private struct Backdrop: View {
    let warm: Bool

    var body: some View {
        // An overlay, so the large rings do not make the window's content larger than the window.
        Stage.base
            .overlay {
                if warm {
                    ForEach(0..<4, id: \.self) { ring in
                        let side = 250 + 170 * CGFloat(ring)
                        RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
                            .strokeBorder(.white.opacity(0.075 - 0.016 * Double(ring)), lineWidth: 1)
                            .frame(width: side, height: side)
                    }
                    .offset(y: -76)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// Back, the dots and the main button. The first and the last page have their main button in the middle instead.
private struct Steps: View {
    let model: WelcomeModel
    let centered: Bool

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(WelcomeModel.Page.allCases, id: \.self) { page in
                    Capsule().fill(page == model.page ? Stage.ink : Stage.faint.opacity(0.6)).frame(width: page == model.page ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(model.page.rawValue + 1) of \(WelcomeModel.Page.allCases.count)")
            HStack {
                if !model.isFirst { Button("Back") { model.back() }.buttonStyle(StageButton(main: false)) }
                Spacer()
                if !centered { Button("Continue") { model.next() }.buttonStyle(StageButton()) }
            }
        }
        .frame(height: 38)
    }
}

private struct Hello: View {
    let model: WelcomeModel
    private static let tools = [("square.grid.2x2", "Apps"), ("doc.on.clipboard", "Clipboard"), ("text.quote", "Snippets"), ("face.smiling", "Emoji"), ("cup.and.saucer", "Keep awake")]

    var body: some View {
        VStack(spacing: 0) {
            AppPicture(size: 132).background { Light(size: 560, strength: 0.42) }
            Heading(text: "Welcome to Headroom", size: 40).padding(.top, 28)
            Text("Your apps, clipboard, snippets and emoji behind one shortcut.\nBuddy in the menu bar watches your memory, CPU and disk.")
                .font(.system(size: 16)).foregroundStyle(Stage.soft).multilineTextAlignment(.center).lineSpacing(4).padding(.top, 12)
            HStack(spacing: 8) {
                ForEach(Self.tools, id: \.1) { symbol, name in
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Stage.warm)
                        Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Stage.ink.opacity(0.85))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(.white.opacity(0.06), in: pill)
                    .overlay { pill.strokeBorder(.white.opacity(0.08)) }
                }
            }
            .padding(.top, 24)
            .accessibilityHidden(true)
            Button("Start setup") { model.next() }.buttonStyle(StageButton(large: true)).padding(.top, 34)
        }
        .padding(.bottom, 26)
    }
}

private struct ShortcutPage: View {
    let model: WelcomeModel

    var body: some View {
        let recording = model.settings.recording == .apps
        VStack(spacing: 0) {
            Badge(text: "Shortcut")
            Heading(text: "One shortcut opens everything").padding(.top, 14)
            Text("Press it in any app to find your apps, clipboard, snippets and emoji.")
                .font(.system(size: 15)).foregroundStyle(Stage.soft).padding(.top, 10)
            Button { model.settings.recording = recording ? nil : .apps } label: {
                Group {
                    if recording {
                        Keys(shortcut: nil)
                    } else if let shortcut = model.settings.shortcuts[.apps] {
                        Keys(shortcut: shortcut)
                    } else {
                        Text("No shortcut").font(.system(size: 20, weight: .medium)).foregroundStyle(Stage.soft).frame(height: 92)
                    }
                }
                .padding(.horizontal, 34)
                .padding(.vertical, 26)
                .background { Light(size: 620, strength: recording ? 0.3 : 0.2).scaleEffect(y: 0.55) }
            }
            .buttonStyle(KeyArea(recording: recording))
            .padding(.top, 30)
            .accessibilityLabel(recording ? "Recording a shortcut" : "Shortcut \(model.shortcut ?? "none"). Record another one")
            Group {
                if recording {
                    Text("Hold ⌘, ⌥ or ⌃ and press a key. Escape keeps the old shortcut.").foregroundStyle(Stage.warm)
                } else if let clash = model.clash {
                    Label(clash, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Stage.warning)
                } else {
                    Text("Click the keys to record another shortcut.").foregroundStyle(Stage.faint)
                }
            }
            .font(.system(size: 13))
            .frame(height: 20)
            .padding(.top, 14)
        }
        .padding(.bottom, 44)
    }
}

private struct Features: View {
    let model: WelcomeModel
    @Bindable var settings: PickerSettings

    var body: some View {
        // Without the permission the switch is on and nothing happens, so the line says why.
        let blocked = settings.expandsSnippets && !model.canPaste
        Sheet(badge: "Features", title: "Choose what to turn on", text: "Everything stays on this Mac. You can change all of it later in the settings.") {
            Line(symbol: "doc.on.clipboard.fill", colors: [0xF0A35E, 0xD9692C], title: "Clipboard history", text: "Keeps what you copy, so you can paste it again.") {
                Switch(label: "Clipboard history", isOn: $settings.keepsHistory)
            }
            Hairline()
            Line(symbol: "textformat", colors: [0xA78BFA, 0x7450E0], title: "Paste as plain text", text: "Return pastes plain text. Shift Return keeps the look.") {
                Switch(label: "Paste as plain text", isOn: $settings.pastesPlain)
            }
            .disabled(!settings.keepsHistory)
            .opacity(settings.keepsHistory ? 1 : 0.4)
            Hairline()
            Line(symbol: "text.quote", colors: [0x4CC9D8, 0x1E94B5], title: "Expand snippets", text: blocked ? "Needs Accessibility from the page before." : "Type a keyword and it turns into your text.", warns: blocked) {
                Switch(label: "Expand snippets", isOn: $settings.expandsSnippets)
            }
        }
    }
}

private struct Done: View {
    let model: WelcomeModel

    var body: some View {
        VStack(spacing: 0) {
            AppPicture(size: 84).background { Light(size: 460, strength: 0.36) }
            Heading(text: "Headroom is ready").padding(.top, 22)
            Text(model.shortcut == nil ? "Click Buddy in the menu bar to open it." : "Press your shortcut in any app.")
                .font(.system(size: 15)).foregroundStyle(Stage.soft).padding(.top, 10)
            if let shortcut = model.settings.shortcuts[.apps] { Keys(shortcut: shortcut, scale: 0.72).padding(.top, 26) }
            HStack(spacing: 10) {
                HStack(spacing: 9) {
                    Buddy().fill(Stage.ink, style: FillStyle(eoFill: true)).frame(width: 18, height: 18)
                    Group {
                        Image(systemName: "wifi")
                        Image(systemName: "magnifyingglass")
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Stage.faint)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 7))
                .accessibilityHidden(true)
                Text("Buddy in the menu bar shows memory, CPU and disk.").font(.system(size: 13)).foregroundStyle(Stage.soft)
            }
            .padding(.top, 26)
            Button("Done") { model.next() }.buttonStyle(StageButton(large: true)).padding(.top, 30)
        }
        .padding(.bottom, 26)
    }
}

/// The words on top and one card with a list below.
private struct Sheet<Content: View>: View {
    let badge: String
    let title: String
    let text: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Badge(text: badge)
            Heading(text: title, size: 32).padding(.top, 12)
            Text(text).font(.system(size: 14)).foregroundStyle(Stage.soft).padding(.top, 8)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 22)
                .padding(.vertical, 4)
                .frame(width: 600)
                .background(.white.opacity(0.05), in: .rect(cornerRadius: 24, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.09)) }
                .padding(.top, 26)
        }
        .padding(.bottom, 44)
    }
}

/// One line of a list: a colored picture, what it is, and its button or switch.
private struct Line<Action: View>: View {
    let symbol: String
    let colors: [Int]
    let title: String
    let text: String
    var note: String?
    var warns = false
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(LinearGradient(colors: colors.map(Stage.hex), startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 11))
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.16)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .medium))
                Text(text).font(.system(size: 13)).foregroundStyle(warns ? Stage.warning : Stage.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(spacing: 5) {
                action
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Stage.faint) }
            }
        }
        .padding(.vertical, 17)
    }
}

private struct Hairline: View {
    var body: some View { Rectangle().fill(Stage.line).frame(height: 1) }
}

/// "Grant access", which turns into a quiet "Granted" by itself.
private struct Grant: View {
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Stage.hex(0x4CD07D)) }
                Text(on ? "Granted" : "Grant access")
            }
            .frame(width: 112)
        }
        .buttonStyle(StageButton(main: false, quiet: on, narrow: true))
        .disabled(on)
    }
}

/// Always in the warm color. The switch of macOS is gray while another app is in front, and that is the case here.
private struct Switch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            pill.fill(isOn ? AnyShapeStyle(Stage.fill) : AnyShapeStyle(Color.white.opacity(0.16)))
                .frame(width: 42, height: 25)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(isOn ? Stage.onFill : .white).frame(width: 21, height: 21).padding(2)
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

private struct Badge: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Stage.warm)
            .padding(.horizontal, 10).frame(height: 23)
            .background(Stage.fill.opacity(0.24), in: pill)
            .overlay { pill.strokeBorder(Stage.warm.opacity(0.22)) }
    }
}

private struct Heading: View {
    let text: String
    var size: CGFloat = 36
    var centered = true

    var body: some View {
        Text(text).font(.system(size: size, weight: .medium)).tracking(-0.5).lineSpacing(1)
            .foregroundStyle(Stage.ink)
            .multilineTextAlignment(centered ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A round button: filled in the one color for the main step, dim for the rest.
private struct StageButton: ButtonStyle {
    var main = true
    var large = false
    /// For a button that only says what is done.
    var quiet = false
    /// Less room at the sides, for a button with a fixed width.
    var narrow = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 14 : 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, large ? 30 : narrow ? 12 : 20)
            .frame(height: large ? 42 : 36)
            .foregroundStyle(main ? Stage.onFill : quiet ? Stage.soft : Stage.ink)
            .background {
                if main {
                    pill.fill(Stage.fill)
                } else {
                    pill.fill(.white.opacity(quiet ? 0.05 : configuration.isPressed ? 0.18 : 0.11))
                }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.capsule)
    }
}

/// The area around the keys. It lights up while it listens for new keys.
private struct KeyArea: ButtonStyle {
    let recording: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(recording ? 0.06 : hovering ? 0.05 : 0), in: .rect(cornerRadius: 24))
            .overlay { if recording { RoundedRectangle(cornerRadius: 24).strokeBorder(Stage.warm.opacity(0.7), lineWidth: 1.5) } }
            .contentShape(.rect(cornerRadius: 24))
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// The shortcut as keys, round like Buddy. Without a shortcut it shows empty keys, for the time it listens.
private struct Keys: View {
    let shortcut: Shortcut?
    var scale: CGFloat = 1
    private static let modifiers: [(flag: Int, symbol: String, name: String)] = [
        (controlKey, "⌃", "control"), (optionKey, "⌥", "option"), (shiftKey, "⇧", "shift"), (cmdKey, "⌘", "command"),
    ]

    var body: some View {
        let side = 92 * scale
        HStack(spacing: 12 * scale) {
            if let shortcut {
                ForEach(Self.modifiers.filter { shortcut.modifiers & $0.flag != 0 }, id: \.flag) { modifier in
                    cap(width: side) {
                        VStack(spacing: 5 * scale) {
                            Text(modifier.symbol).font(.system(size: 26 * scale, weight: .medium))
                            Text(modifier.name).font(.system(size: 12 * scale, weight: .medium)).foregroundStyle(Stage.soft)
                        }
                    }
                }
                if shortcut.code == kVK_Space {
                    cap(width: side * 2.6) { Text("space").font(.system(size: 13 * scale, weight: .medium)).foregroundStyle(Stage.soft) }
                } else {
                    cap(width: shortcut.key.count > 2 ? side * 1.5 : side) {
                        Text(shortcut.key).font(.system(size: (shortcut.key.count > 2 ? 17 : 30) * scale, weight: .medium))
                    }
                }
            } else {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 24 * scale, style: .continuous).strokeBorder(Stage.warm.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])).frame(width: side, height: side)
                }
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    private func cap(width: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
        return content()
            .frame(width: width, height: 92 * scale)
            .background {
                shape.fill(LinearGradient(colors: [Stage.hex(0x3A3431), Stage.hex(0x221E1C)], startPoint: .top, endPoint: .bottom))
            }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom)) }
            .shadow(color: .black.opacity(0.5), radius: 9 * scale, y: 6 * scale)
    }
}

/// Soft light behind the main thing of a page. A gradient that is drawn once, not a blur, and it does not change the layout.
private struct Light: View {
    let size: CGFloat
    let strength: Double

    var body: some View {
        RadialGradient(colors: [Stage.fill.opacity(strength), Stage.fill.opacity(strength * 0.3), .clear], center: .center, startRadius: 0, endRadius: size / 2)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct AppPicture: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSImage(named: NSImage.applicationIconName) ?? NSImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The same drawing as the menu bar icon in main.m, on its grid of 18 points. Needs the even-odd rule, which leaves the room and the eyes empty.
private struct Buddy: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 18
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * unit, y: rect.minY + y * unit, width: width * unit, height: height * unit)
        }
        func corners(_ top: CGFloat, _ bottom: CGFloat) -> RectangleCornerRadii {
            RectangleCornerRadii(topLeading: top * unit, bottomLeading: bottom * unit, bottomTrailing: bottom * unit, topTrailing: top * unit)
        }
        var path = Path()
        path.addRoundedRect(in: box(0.85, 0.85, 16.3, 16.3), cornerRadii: corners(5.15, 5.15), style: .circular)
        path.addRoundedRect(in: box(2.35, 2.35, 13.3, 13.3), cornerRadii: corners(3.65, 3.65), style: .circular)
        path.addRoundedRect(in: box(3.7, 6.9, 10.6, 7.5), cornerRadii: corners(4.4, 2.4), style: .circular)
        path.addEllipse(in: box(6.4, 8.45, 1.6, 2.5))
        path.addEllipse(in: box(10, 8.45, 1.6, 2.5))
        return path
    }
}
