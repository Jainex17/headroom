import HeadroomCore
import SwiftUI

struct StorageScreen: View {
    let model: AppModel

    var body: some View {
        let folder = model.currentFolder
        if let folder { folderBar(folder) }
        if let progress = model.scanProgress, model.scan == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("Looking through your files").font(.headline)
                Text("\(progress.files.formatted()) files, \(Format.disk(progress.bytes))").foregroundStyle(Color.softInk).monospacedDigit()
                Button("Stop") { model.stopScan() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let scan = model.scan {
            ScrollView {
                VStack(spacing: 0) {
                    if let folder {
                        VStack(spacing: 0) {
                            Rows(Array(folder.children.prefix(100))) { row($0) }
                            let rest = folder.children.dropFirst(100).reduce(folder.smallerSize) { $0 + $1.size }
                            if rest > 0 {
                                if !folder.children.isEmpty { RowLine() }
                                plain("Smaller items", nil, rest, "ellipsis")
                            }
                        }
                        .card()
                    } else {
                        if let disk = model.disk {
                            Summary(ring: ring(disk), value: Format.disk(disk.available), caption: "free of \(Format.disk(disk.total))", status: status(disk.available)) {
                                if model.scanProgress != nil {
                                    ProgressView().controlSize(.small)
                                    IconButton(symbol: "stop.circle", help: "Stop scanning") { model.stopScan() }
                                } else {
                                    IconButton(symbol: "arrow.clockwise", help: "Scan again") { model.startScan() }
                                }
                            }
                        }
                        SectionTitle(title: "Scanned \(scan.date.formatted(.relative(presentation: .named)))")
                        VStack(spacing: 0) {
                            Rows(scan.roots.filter { $0.size >= 100_000_000 }) { row($0, isRoot: true) }
                            RowLine()
                            plain("macOS and other", scan.skipped.isEmpty ? "System files" : "System files and private folders", model.uncounted, "apple.logo")
                        }
                        .card()
                        if !model.hasFullDiskAccess { accessHint }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
            .id(model.openFolders.last ?? "")
        } else {
            Button("Scan my Mac") { model.startScan() }.buttonStyle(PillStyle()).frame(width: 160).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func folderBar(_ folder: StorageNode) -> some View {
        HStack(spacing: 10) {
            Button { model.openFolders.removeLast() } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28).glass(.circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            .help("Back")
            .accessibilityLabel("Back")
            Text(folder.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(Format.disk(folder.size)).foregroundStyle(Color.softInk).monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private func row(_ node: StorageNode, isRoot: Bool = false) -> some View {
        let isApp = node.name.hasSuffix(".app")
        let opens = node.isFolder && !isApp && !node.children.isEmpty
        let reason = isRoot ? nil : model.reasonToKeep(node.path)
        return Row(title: node.name, action: opens ? { model.openFolders.append(node.path) } : nil) {
            if isApp {
                AppIcon(path: node.path)
            } else {
                IconTile(symbol: symbol(node, isRoot: isRoot), color: node.isFolder ? .terracotta : .stone)
            }
        } trailing: { hovering in
            HStack(spacing: 8) {
                if hovering, !isRoot {
                    if let reason {
                        IconButton(symbol: "magnifyingglass", help: "Show in Finder. \(reason)") { model.showInFinder(node.path) }
                    } else {
                        IconButton(symbol: "trash", help: "Move to Trash") { model.askToTrash(node) }
                    }
                }
                Text(Format.disk(node.size))
                Chevron().opacity(opens ? 1 : 0)
            }
        }
        .contextMenu {
            Button("Show in Finder") { model.showInFinder(node.path) }
            if !isRoot, reason == nil { Button("Move to Trash") { model.askToTrash(node) } }
        }
    }

    private func plain(_ title: String, _ subtitle: String?, _ size: UInt64, _ symbol: String) -> some View {
        Row(title: title, subtitle: subtitle) {
            IconTile(symbol: symbol, color: .stone)
        } trailing: { _ in
            HStack(spacing: 8) { Text(Format.disk(size)); Chevron().hidden() }
        }
    }

    private var accessHint: some View {
        HStack(spacing: 10) {
            Text("Documents, Downloads and other private folders were not scanned.").font(.system(size: 11)).foregroundStyle(Color.softInk)
            Spacer(minLength: 0)
            Button("Allow...") { model.openFullDiskAccessSettings() }.buttonStyle(SmallStyle())
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
    }

    private func symbol(_ node: StorageNode, isRoot: Bool) -> String {
        guard isRoot else { return node.isFolder ? "folder" : "doc" }
        if node.path == NSHomeDirectory() { return "house" }
        return node.path == "/Applications" ? "square.grid.2x2" : "folder"
    }

    private func ring(_ disk: DiskSnapshot) -> Ring {
        let free = disk.available
        return Ring(fraction: disk.usedFraction, color: free < 10_000_000_000 ? .critical : free < 25_000_000_000 ? .warning : .disk, symbol: "internaldrive")
    }

    private func status(_ free: UInt64) -> String {
        if free < 10_000_000_000 { return "Your disk is almost full. Open Clean up." }
        if free < 25_000_000_000 { return "Your disk is getting full." }
        return "Your Mac has enough free space."
    }
}
