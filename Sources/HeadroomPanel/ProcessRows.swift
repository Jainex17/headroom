import HeadroomCore
import SwiftUI

/// The list of the Memory and CPU tabs. They differ only in the number on the right.
struct ProcessRows: View {
    let model: AppModel
    let groups: [ProcessGroup]
    let itemValue: (ProcessItem) -> String
    let groupValue: (ProcessGroup) -> String

    var body: some View {
        Rows(groups) { group in
            let open = model.openGroups.contains(group.id)
            GroupRow(model: model, group: group, open: open, value: groupValue(group)) { model.toggleGroup(group.id) }
            if open, model.screen == .cpu, group.unlistedCPU >= 0.1 {
                Row(title: "Other work", subtitle: "System services and ended tasks", inline: true) {
                    Circle().fill(Color.faintInk).frame(width: 5, height: 5)
                } trailing: { _ in Text(Format.percent(group.unlistedCPU)) }
            }
            if open, group.items.count > 1 {
                ForEach(group.items) { item in
                    Row(title: item.name, subtitle: Format.detail(of: item), inline: true) {
                        Circle().fill(Color.faintInk).frame(width: 5, height: 5)
                    } trailing: { hovering in
                        QuitValue(model: model, name: item.name, key: AppModel.key(item), value: itemValue(item), shows: hovering && item.canQuit) {
                            model.askToQuit(item, force: $0)
                        }
                    }
                    .help("Process \(item.id.pid)\n\(item.path)")
                }
            }
        }
        .padding(.vertical, 4)
        .card()
        .onHover { model.holdOrder = $0 }
    }
}

/// An app, or all processes of one tool.
struct GroupRow: View {
    let model: AppModel
    let group: ProcessGroup
    let open: Bool
    let value: String
    let action: () -> Void

    var body: some View {
        let single = group.items.count == 1 ? group.items[0] : nil
        let isSystem = group.id == ProcessRules.systemGroupName
        let canQuit = group.canQuit || single?.canQuit == true
        let key = group.canQuit ? group.id : single.map(AppModel.key) ?? group.id
        let quit = { (force: Bool) in
            if group.canQuit { model.askToQuit(group, force: force) } else if let single { model.askToQuit(single, force: force) }
        }
        Row(title: isSystem ? "macOS" : group.name, subtitle: subtitle(single, isSystem), inline: true, quiet: true, action: single == nil ? action : nil) {
            if let bundle = group.bundlePath {
                AppIcon(path: bundle)
            } else {
                IconTile(symbol: isSystem ? "apple.logo" : "terminal")
            }
        } trailing: { hovering in
            HStack(spacing: 8) {
                QuitValue(model: model, name: group.name, key: key, value: value, shows: hovering && canQuit, quit: quit)
                Chevron(open: open).opacity(single == nil ? 1 : 0)
            }
        }
        .contextMenu {
            if canQuit {
                Button("Quit") { quit(false) }
                Button("Force quit") { quit(true) }
            }
        }
    }

    private func subtitle(_ single: ProcessItem?, _ isSystem: Bool) -> String? {
        var parts: [String] = []
        if isSystem { parts.append("Needed by your Mac") }
        else if let single { if let detail = Format.detail(of: single) { parts.append(detail) } }
        else if group.bundlePath == nil { parts.append("\(group.items.count) processes") }
        if model.screen == .memory, group.cpu >= 10 { parts.append("\(Format.percent(group.cpu)) CPU") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// The number, or a Quit button in its place while the pointer is over the row.
struct QuitValue: View {
    let model: AppModel
    let name: String
    let key: String
    let value: String
    let shows: Bool
    let quit: (Bool) -> Void

    var body: some View {
        switch model.quitState(key) {
        case .waiting: ProgressView().controlSize(.mini)
        case .stuck: Button("Force quit") { quit(true) }.buttonStyle(SmallStyle()).help("\(name) is still open")
        case .idle:
            ZStack(alignment: .trailing) {
                Text(value).opacity(shows ? 0 : 1)
                if shows { Button("Quit") { quit(false) }.buttonStyle(SmallStyle()).help("Quit \(name)").transition(.opacity) }
            }
        }
    }
}
