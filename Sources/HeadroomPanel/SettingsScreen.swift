import HeadroomCore
import SwiftUI

struct SettingsScreen: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    Row(title: "Open at login") {
                        IconTile(symbol: "power")
                    } trailing: { _ in
                        Toggle("Open at login", isOn: Binding { model.opensAtLogin } set: { model.setOpensAtLogin($0) })
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    }
                    Row(title: "Full Disk Access", subtitle: model.hasFullDiskAccess ? nil : "Lets Headroom see private folders") {
                        IconTile(symbol: "hand.raised")
                    } trailing: { _ in
                        if model.hasFullDiskAccess { Text("On") } else { Button("Allow...") { model.openFullDiskAccessSettings() }.buttonStyle(SmallStyle()) }
                    }
                }
                .card()
                PickerSettingsCard(model: model, settings: model.picker)
                VStack(spacing: 0) {
                    Row(title: "Scan all files again", subtitle: "Takes about 15 seconds", action: {
                        model.screen = .storage
                        model.startScan(.full)
                    }) { IconTile(symbol: "arrow.clockwise") } trailing: { _ in Chevron() }
                    Row(title: "Empty Trash...", action: { model.askToEmptyTrash() }) { IconTile(symbol: "trash") } trailing: { _ in EmptyView() }
                    Row(title: "Show the welcome window", action: { model.showWelcome() }) { IconTile(symbol: "hand.wave") } trailing: { _ in Chevron() }
                }
                .card()
                Button("Quit Headroom") {
                    // The parent is the menu bar part.
                    if getppid() > 1 { kill(getppid(), SIGTERM) }
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(PillStyle(filled: false))
            }
            .padding(.bottom, 14)
        }
        .listArea()
    }
}
