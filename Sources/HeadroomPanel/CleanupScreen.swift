import HeadroomCore
import SwiftUI

struct CleanupScreen: View {
    let model: AppModel

    var body: some View {
        if let items = model.cleanupItems {
            let selected = model.selectedItems.reduce(0) { $0 + $1.size }
            ScrollView {
                VStack(spacing: 0) {
                    summary(items, selected)
                    let free = items.filter { $0.usedBy == nil }
                    section("Safe to remove", free.filter { $0.safety == .rebuildable }, selectsAll: true)
                    section("Finished worktrees", free.filter { $0.safety == .finishedWorktree })
                    section("Projects unchanged for \(CleanupFinder.idleDays) days", free.filter { $0.safety == .idleProject })
                    VStack(spacing: 0) {
                        let review = free.filter { $0.safety == .review }
                        let used = items.filter { $0.usedBy != nil }
                        closed("review", "Look first", "eye", .honey, review)
                        if !review.isEmpty, !used.isEmpty { RowLine() }
                        closed("used", "In use now", "lock.fill", .stone, used)
                    }
                    .card()
                    .padding(.top, 14)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
            Group {
                if model.offersEmptyTrash {
                    Button("Empty Trash...") { model.askToEmptyTrash() }
                } else {
                    Button(selected == 0 ? "Select items to remove" : "Move \(Format.disk(selected)) to Trash") { model.askToClean() }
                        .disabled(selected == 0 || model.busy != nil)
                }
            }
            .buttonStyle(PillStyle())
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        } else {
            Text("Looking for files you can remove").foregroundStyle(Color.softInk).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func summary(_ items: [CleanupItem], _ selected: UInt64) -> some View {
        let all = items.filter { $0.usedBy == nil }.reduce(0) { $0 + $1.size }
        let checked = model.cleanupDate.map { "Checked \($0.formatted(.relative(presentation: .named)))" } ?? ""
        return Summary(
            ring: Ring(fraction: all == 0 ? 0 : Double(selected) / Double(all), color: .accent, symbol: "trash"),
            value: Format.disk(selected), caption: "selected", status: model.findingCleanup ? "Checking again" : checked
        ) {
            if model.findingCleanup {
                ProgressView().controlSize(.small)
            } else {
                IconButton(symbol: "arrow.clockwise", help: "Look again") { model.findCleanup() }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ items: [CleanupItem], selectsAll: Bool = false) -> some View {
        if !items.isEmpty {
            let all = items.allSatisfy(model.isSelected)
            SectionTitle(title: title, button: selectsAll ? (all ? "Select none" : "Select all") : nil) { model.select(items, !all) }
            list(items).card()
        }
    }

    /// One line that opens in place, so risky items do not mix with safe ones.
    @ViewBuilder private func closed(_ id: String, _ title: String, _ symbol: String, _ color: Color, _ items: [CleanupItem]) -> some View {
        if !items.isEmpty {
            let open = model.openGroups.contains(id)
            Row(title: title, subtitle: "\(items.count) \(items.count == 1 ? "item" : "items")", action: { model.toggleGroup(id) }) {
                IconTile(symbol: symbol, color: color)
            } trailing: { _ in
                HStack(spacing: 8) { Text(Format.disk(items.reduce(0) { $0 + $1.size })); Chevron(open: open) }
            }
            if open {
                RowLine()
                list(items)
            }
        }
    }

    private func list(_ items: [CleanupItem]) -> some View {
        Rows(items, inset: 76) { item in
            row(item)
            if model.openGroups.contains(item.path) { ItemDetails(model: model, item: item) }
        }
    }

    private func row(_ item: CleanupItem) -> some View {
        let subtitle = item.usedBy.map { "\($0) is using it" }
            ?? (item.onlyHere.isEmpty ? item.lastChanged.map { "Changed \(Format.day($0))" } : "Has files that are not in Git")
        return Row(title: item.title, subtitle: subtitle, warns: !item.onlyHere.isEmpty, action: { model.toggleGroup(item.path) }) {
            HStack(spacing: 8) {
                if item.usedBy == nil {
                    Toggle("Select \(item.title)", isOn: Binding { model.isSelected(item) } set: { model.select([item], $0) }).toggleStyle(CheckStyle())
                } else {
                    Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Color.softInk).frame(width: 22)
                }
                ItemIcon(item: item)
            }
        } trailing: { _ in
            HStack(spacing: 8) {
                Text(Format.disk(item.size))
                Chevron(open: model.openGroups.contains(item.path))
            }
        }
    }
}

/// Why an item is safe or not, under its row.
struct ItemDetails: View {
    let model: AppModel
    let item: CleanupItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(item.proof) \(item.effect)").fixedSize(horizontal: false, vertical: true)
            if !item.onlyHere.isEmpty {
                let more = item.onlyHere.count - 3
                CheckLine(
                    text: "Only here: \(item.onlyHere.prefix(3).joined(separator: ", "))\(more > 0 ? " and \(more) more" : ""). Look at these first.",
                    symbol: "exclamationmark.triangle.fill", color: .warning)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(facts, id: \.self) { CheckLine(text: $0) }
            }
            HStack {
                Text(Format.path(item.path)).font(.system(size: 11)).foregroundStyle(Color.softInk).lineLimit(1).truncationMode(.middle).help(item.path)
                Spacer(minLength: 8)
                Button("Show in Finder") { model.showInFinder(item.path) }.buttonStyle(SmallStyle())
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    private var facts: [String] {
        let removals = model.history.removals(of: item.path)
        guard let last = removals.last else { return item.checks }
        let times = removals.count == 1 ? "once" : "\(removals.count) times"
        return item.checks + ["You removed it \(times) before, last on \(Format.day(last))"]
    }
}

/// The app's own icon where there is one, otherwise a symbol for the kind of item.
struct ItemIcon: View {
    let item: CleanupItem
    @MainActor private static var apps: [String: String?] = [:]

    var body: some View {
        if let app { AppIcon(path: app) } else { IconTile(symbol: symbol.0, color: symbol.1) }
    }

    private var symbol: (String, Color) {
        switch item.safety {
        case .finishedWorktree: ("arrow.triangle.branch", .olive)
        case .idleProject: ("hammer", .wine)
        case .rebuildable: ("shippingbox", .caramel)
        case .review: item.path.contains("/Library/Logs/") ? ("doc.text", .stone) : ("folder", .honey)
        }
    }

    @MainActor private var app: String? {
        if let known = Self.apps[item.path] { return known }
        let folder = (item.path as NSString).lastPathComponent
        let id = switch folder {
        case "Google", "crx_cache": "com.google.Chrome"
        case "t3code-updater": "com.t3tools.t3code"
        case "vm_bundles": "com.anthropic.claudefordesktop"
        default: folder
        }
        let found = id.contains(".") ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path : nil
        Self.apps[item.path] = found
        return found
    }
}
