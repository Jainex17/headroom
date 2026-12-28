import HeadroomCore
import SwiftUI

struct PanelView: View {
    let model: AppModel
    static let size = CGSize(width: 360, height: 540)

    var body: some View {
        VStack(spacing: 0) {
            // Its tooltip lies over the numbers below.
            TopLine(model: model).zIndex(1)
            Overview(model: model)
            VStack(spacing: 0) {
                switch model.screen {
                case .memory: MemoryScreen(model: model)
                case .cpu: ProcessorScreen(model: model)
                case .storage: StorageScreen(model: model)
                case .cleanup: CleanupScreen(model: model)
                case .settings: SettingsScreen(model: model)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .pageChange()
            .id(model.screen)
            if [.memory, .cpu, .storage].contains(model.screen) {
                Button("Clean up") { model.screen = .cleanup }
                    .buttonStyle(PillStyle())
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
            }
        }
        .font(.system(size: 13))
        .scrollBounceBehavior(.basedOnSize)
        // A visible scroll bar takes width, and then the cards and the button below them do not line up.
        .scrollIndicators(.never)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(Color.panel.opacity(Self.tint))
        .tint(.accent)
        .foregroundStyle(Color.ink)
        .overlay(alignment: .top) { toast.animation(.snappy(duration: 0.25), value: model.notice?.text ?? model.busy) }
        .overlay { ZStack { if let request = model.confirmation { confirm(request).transition(.opacity) } }.animation(Motion.fade, value: model.confirmation != nil) }
    }

    /// How much of the panel's color lies over the glass. Enough for text to stay readable on any wallpaper.
    static var tint: Double {
        if #available(macOS 26, *) { 0.64 } else { 0.9 }
    }

    /// Floats over the top, so nothing below it moves.
    @ViewBuilder private var toast: some View {
        if let busy = model.busy {
            toast { ProgressView().controlSize(.small); Text(busy); Spacer(minLength: 0) }
        } else if let notice = model.notice {
            toast {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if notice.offersEmptyTrash, model.screen != .cleanup || !model.offersEmptyTrash {
                    Button("Empty...") { model.askToEmptyTrash() }.buttonStyle(SmallStyle())
                }
                IconButton(symbol: "xmark", help: "Dismiss") { model.notice = nil }
            }
        }
    }

    private func toast(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8, content: content)
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 40)
            .glass(.rect(cornerRadius: 14), tint: .panel.opacity(0.75))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .padding(10)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// Drawn inside the panel, because a system alert would close the menu bar window.
    private func confirm(_ request: Confirmation) -> some View {
        ZStack {
            Color.black.opacity(0.5).onTapGesture { model.confirmation = nil }
            VStack(alignment: .leading, spacing: 8) {
                Text(request.title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                Text(request.message).font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(8)
                HStack(spacing: 10) {
                    Button("Cancel") { model.confirmation = nil }.buttonStyle(PillStyle(filled: false)).keyboardShortcut(.cancelAction)
                    Button(request.button) {
                        model.confirmation = nil
                        request.action()
                    }
                    .buttonStyle(PillStyle())
                }
                .padding(.top, 8)
            }
            .padding(16)
            .frame(width: 280)
            .glass(.rect(cornerRadius: 20), tint: .panel.opacity(0.8))
            .shadow(color: .black.opacity(0.3), radius: 20)
        }
        .clipShape(.rect(cornerRadius: 18))
    }
}
