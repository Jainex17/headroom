import HeadroomCore
import SwiftUI

/// How much memory, CPU and disk is free, as three tiles that are also the tabs.
/// One number each, all in percent. The help text has what is used and the gigabytes.
struct Overview: View {
    let model: AppModel
    private static let tabs = [Screen.memory, .cpu, .storage], gap: CGFloat = 10
    /// The orange stays at the last tile while it fades out for the settings.
    @State private var place = 0

    var body: some View {
        HStack(spacing: Self.gap) {
            tile(.memory, "memorychip", "Memory", model.memory.map { $0.usedFraction * 100 }, memory)
            tile(.cpu, "cpu", "CPU", model.cpu, cpu)
            tile(.storage, "internaldrive", "Disk", model.disk.map { $0.usedFraction * 100 }, disk)
        }
        .background { cards }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .onChange(of: model.screen, initial: true) { _, screen in place = Self.tabs.firstIndex(of: screen) ?? place }
    }

    /// One orange tile that slides to the open tab, over three gray ones.
    private var cards: some View {
        GeometryReader { space in
            let width = (space.size.width - 2 * Self.gap) / 3
            HStack(spacing: Self.gap) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 18).fill(Color.card) } }
            RoundedRectangle(cornerRadius: 18).fill(Color.fill)
                .frame(width: width)
                .offset(x: CGFloat(place) * (width + Self.gap))
                .opacity(Self.tabs.contains(model.screen) ? 1 : 0)
                .animation(Motion.move, value: place)
                .animation(Motion.fade, value: model.screen)
        }
    }

    /// A color and a sign mark a low number, and the help text says why.
    private struct Status {
        var color: Color?
        let help: String
    }

    private func tile(_ screen: Screen, _ symbol: String, _ name: String, _ percentUsed: Double?, _ status: Status) -> some View {
        let on = model.screen == screen
        let free = percentUsed.map { 100 - min(100, max(0, Int($0.rounded()))) }
        return Button { model.screen = screen } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    Spacer(minLength: 0)
                    // The colors do not show on the orange of the open tab, the sign does.
                    if let color = status.color {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(on ? Color.onAccent : color)
                            .transition(.opacity)
                    }
                }
                .frame(height: 18)
                .padding(.bottom, 6)
                // The digits just change. Rolling digits doubled the CPU use of the open panel and took 15 MB more.
                Text(free.map { "\($0)%" } ?? "...").font(.system(size: 21, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(on ? Color.onAccent : status.color ?? .ink)
                    .frame(height: 26)
                Text("\(name) free").font(.system(size: 11)).foregroundStyle(on ? Color.onAccent : .softInk)
            }
            .foregroundStyle(on ? Color.onAccent : .ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect(cornerRadius: 18))
            .animation(Motion.fade, value: on)
        }
        .buttonStyle(PressStyle())
        .help(status.help)
        .accessibilityLabel(status.help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var memory: Status {
        guard let memory = model.memory else { return Status(help: "Memory") }
        let numbers = "Memory: \(Format.memory(memory.total - memory.used)) free, \(Format.memory(memory.used)) of \(Format.memory(memory.total)) used."
        return switch memory.pressure {
        case .normal: Status(help: numbers)
        case .warning: Status(color: .warning, help: numbers + " Memory is getting tight. Quit something large.")
        case .critical: Status(color: .critical, help: numbers + " Memory is full. Quit something large now.")
        }
    }

    private var cpu: Status {
        guard let cpu = model.cpu else { return Status(help: "CPU") }
        let numbers = "\(Int(cpu.rounded()))% of the CPU in use."
        if model.isHot { return Status(color: .warning, help: numbers + " Your Mac is hot, so macOS slows it down.") }
        if cpu >= 80 { return Status(color: .warning, help: numbers + " The top of the list is the reason.") }
        return Status(help: numbers)
    }

    private var disk: Status {
        guard let disk = model.disk else { return Status(help: "Disk") }
        let numbers = "Disk: \(Format.disk(disk.available)) free, \(Format.disk(disk.used)) of \(Format.disk(disk.total)) used."
        if disk.available < 10_000_000_000 { return Status(color: .critical, help: numbers + " Open Clean up.") }
        if disk.available < 25_000_000_000 { return Status(color: .warning, help: numbers + " Your disk is getting full.") }
        return Status(help: numbers)
    }
}
