import HeadroomCore
import SwiftUI

struct StorageScreen: View {
    let model: AppModel

    var body: some View {
        let folder = model.currentFolder
        if let folder { BackBar(title: folder.name, detail: Format.disk(folder.size)) { model.openFolders.removeLast() } }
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
                                plain("Smaller items", nil, rest, "ellipsis")
                            }
                        }
                        .card()
                    } else {
                        SectionTitle(title: "Scanned \(scan.date.formatted(.relative(presentation: .named)))", top: 6)
                            .overlay(alignment: .trailing) {
                                HStack(spacing: 4) {
                                    if model.scanProgress != nil {
                                        ProgressView().controlSize(.small)
                                        IconButton(symbol: "stop.circle", help: "Stop scanning") { model.stopScan() }
                                    } else {
                                        IconButton(symbol: "arrow.clockwise", help: "Scan again") { model.startScan() }
                                    }
                                }
                                .padding(.trailing, 6)
                            }
                        VStack(spacing: 0) {
                            Rows(scan.roots.filter { $0.size >= 100_000_000 }) { row($0, isRoot: true) }
                            plain("macOS and other", scan.skipped.isEmpty ? "System files" : "System files and private folders", model.uncounted, "apple.logo")
                        }
                        .card()
                        if !model.hasFullDiskAccess { accessHint }
                    }
                }
                .padding(.bottom, 4)
            }
            .listArea(gap: folder == nil ? 8 : 0)
            .id(model.openFolders.last ?? "")
        } else {
            Button("Scan my Mac") { model.startScan() }.buttonStyle(PillStyle()).frame(width: 160).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ node: StorageNode, isRoot: Bool = false) -> some View {
        let isApp = node.name.hasSuffix(".app")
        let opens = node.isFolder && !isApp && !node.children.isEmpty
        let reason = isRoot ? nil : model.reasonToKeep(node.path)
        return Row(title: node.name, action: opens ? { model.openFolders.append(node.path) } : nil) {
            if isApp {
                AppIcon(path: node.path)
            } else {
                IconTile(symbol: symbol(node, isRoot: isRoot))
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
            IconTile(symbol: symbol)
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
}
