import HeadroomCore
import SwiftUI

struct MemoryScreen: View {
    let model: AppModel
    @State private var showsSmall = false
    private let small: UInt64 = 100 << 20

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let memory = model.memory {
                    Summary(
                        ring: ring(memory), value: Format.memory(memory.used), caption: "of \(Format.memory(memory.total)) used",
                        status: status(memory.pressure)) {}
                }
                SectionTitle(title: "Apps and tools")
                Rows(model.groups.filter { showsSmall || $0.footprint >= small }) { group in
                    let open = model.openGroups.contains(group.id)
                    GroupRow(model: model, group: group, open: open) { model.toggleGroup(group.id) }
                    if open, group.items.count > 1 {
                        ForEach(group.items) { item in
                            Row(title: item.name, subtitle: Format.detail(of: item)) {
                                Circle().fill(Color.faintInk).frame(width: 5, height: 5)
                            } trailing: { hovering in
                                QuitValue(model: model, name: item.name, key: AppModel.key(item), size: item.footprint, shows: hovering && item.canQuit) {
                                    model.askToQuit(item, force: $0)
                                }
                            }
                            .help("Process \(item.id.pid)\n\(item.path)")
                        }
                    }
                }
                .card()
                .onHover { model.holdOrder = $0 }
                let hidden = model.groups.count { $0.footprint < small }
                if hidden > 0 {
                    Button(showsSmall ? "Hide small ones" : "Show \(hidden) small ones") { showsSmall.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.tint).padding(12)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private func ring(_ memory: MemorySnapshot) -> Ring {
        let color: Color = switch memory.pressure {
        case .normal: .memory
        case .warning: .warning
        case .critical: .critical
        }
        return Ring(fraction: memory.usedFraction, color: color, symbol: "memorychip")
    }

    private func status(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "Your Mac has enough memory."
        case .warning: "Memory is getting tight. Quit something large."
        case .critical: "Memory is full. Quit something large now."
        }
    }
}

/// An app, or all processes of one tool.
struct GroupRow: View {
    let model: AppModel
    let group: ProcessGroup
    let open: Bool
    let action: () -> Void

    var body: some View {
        let single = group.items.count == 1 ? group.items[0] : nil
        let isSystem = group.id == ProcessRules.systemGroupName
        let canQuit = group.canQuit || single?.canQuit == true
        let key = group.canQuit ? group.id : single.map(AppModel.key) ?? group.id
        let quit = { (force: Bool) in
            if group.canQuit { model.askToQuit(group, force: force) } else if let single { model.askToQuit(single, force: force) }
        }
        Row(title: isSystem ? "macOS" : group.name, subtitle: subtitle(single, isSystem), action: single == nil ? action : nil) {
            if let bundle = group.bundlePath {
                AppIcon(path: bundle)
            } else {
                IconTile(symbol: isSystem ? "apple.logo" : "terminal", color: .stone)
            }
        } trailing: { hovering in
            HStack(spacing: 8) {
                QuitValue(model: model, name: group.name, key: key, size: group.footprint, shows: hovering && canQuit, quit: quit)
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
        if group.cpu >= 20 { parts.append("\(Int(group.cpu))% CPU") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// The size, or a Quit button in its place while the pointer is over the row.
struct QuitValue: View {
    let model: AppModel
    let name: String
    let key: String
    let size: UInt64
    let shows: Bool
    let quit: (Bool) -> Void

    var body: some View {
        switch model.quitState(key) {
        case .waiting: ProgressView().controlSize(.mini)
        case .stuck: Button("Force quit") { quit(true) }.buttonStyle(SmallStyle()).help("\(name) is still open")
        case .idle:
            ZStack(alignment: .trailing) {
                Text(Format.memory(size)).opacity(shows ? 0 : 1)
                if shows { Button("Quit") { quit(false) }.buttonStyle(SmallStyle()).help("Quit \(name)") }
            }
        }
    }
}
