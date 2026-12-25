import HeadroomCore
import SwiftUI

struct SettingsScreen: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                Row(title: "Open at login") {
                    IconTile(symbol: "power", color: .olive)
                } trailing: { _ in
                    Toggle("Open at login", isOn: Binding { model.opensAtLogin } set: { model.setOpensAtLogin($0) })
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
                RowLine()
                Row(title: "Full Disk Access", subtitle: model.hasFullDiskAccess ? nil : "Lets Headroom see private folders") {
                    IconTile(symbol: "hand.raised", color: .terracotta)
                } trailing: { _ in
                    if model.hasFullDiskAccess { Text("On") } else { Button("Allow...") { model.openFullDiskAccessSettings() }.buttonStyle(SmallStyle()) }
                }
            }
            .card()
            VStack(spacing: 0) {
                Row(title: "Scan all files again", subtitle: "Takes about 15 seconds", action: {
                    model.screen = .storage
                    model.startScan(.full)
                }) { IconTile(symbol: "arrow.clockwise", color: .wine) } trailing: { _ in Chevron() }
                RowLine()
                Row(title: "Empty Trash...", action: { model.askToEmptyTrash() }) { IconTile(symbol: "trash", color: .stone) } trailing: { _ in EmptyView() }
            }
            .card()
            Spacer()
            Button("Quit Headroom") {
                // The parent is the menu bar part.
                if getppid() > 1 { kill(getppid(), SIGTERM) }
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(PillStyle(filled: false))
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}
