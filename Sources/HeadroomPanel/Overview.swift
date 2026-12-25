import HeadroomCore
import SwiftUI

/// How much memory, CPU and disk is free, as three tiles like in Control Center. They stay at the top of every tab.
struct Overview: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            tile(.memory, "memorychip", model.memory.map { Format.memory($0.total - $0.used) }, memory)
            tile(.cpu, "cpu", model.cpu.map { "\(100 - Int($0.rounded()))%" }, cpu)
            tile(.storage, "internaldrive", model.disk.map { Format.disk($0.available) }, disk)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
    }

    /// The label always says what the number is. A color marks a low number, and the help text says why.
    private struct Status {
        let label: String
        var color: Color?
        let help: String
    }

    private func tile(_ screen: Screen, _ symbol: String, _ value: String?, _ status: Status) -> some View {
        let on = model.screen == screen
        return Button { model.screen = screen } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(on ? Color.onAccent : .ink)
                    .frame(width: 30, height: 30)
                    .background(on ? Color.fill : .tile, in: .circle)
                    .padding(.bottom, 8)
                number(value ?? "...")
                Text(status.label).font(.system(size: 11)).foregroundStyle(status.color ?? .softInk)
            }
            .lineLimit(1)
            .padding(12)
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(status.help)
        .accessibilityLabel(status.help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The unit is smaller than the number.
    private func number(_ value: String) -> some View {
        let digits = value.prefix { $0.isNumber || $0 == "." || $0 == "," }
        let unit = value.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            if !digits.isEmpty { Text(digits).font(.system(size: 17, weight: .semibold)).monospacedDigit() }
            Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.softInk)
        }
        .frame(height: 21)
    }

    private var memory: Status {
        guard let memory = model.memory else { return Status(label: "Memory free", help: "Memory") }
        let numbers = "\(Format.memory(memory.used)) of \(Format.memory(memory.total)) memory used."
        return switch memory.pressure {
        case .normal: Status(label: "Memory free", help: numbers)
        case .warning: Status(label: "Memory free", color: .warning, help: numbers + " Memory is getting tight. Quit something large.")
        case .critical: Status(label: "Memory free", color: .critical, help: numbers + " Memory is full. Quit something large now.")
        }
    }

    private var cpu: Status {
        guard let cpu = model.cpu else { return Status(label: "CPU free", help: "CPU") }
        let numbers = "\(Int(cpu.rounded()))% of the CPU in use."
        if model.isHot { return Status(label: "CPU free, hot", color: .warning, help: numbers + " Your Mac is hot, so macOS slows it down.") }
        if cpu >= 80 { return Status(label: "CPU free", color: .warning, help: numbers + " The top of the list is the reason.") }
        return Status(label: "CPU free", help: numbers)
    }

    private var disk: Status {
        guard let disk = model.disk else { return Status(label: "Disk free", help: "Disk") }
        let numbers = "\(Format.disk(disk.available)) free of \(Format.disk(disk.total))."
        if disk.available < 10_000_000_000 { return Status(label: "Disk free", color: .critical, help: numbers + " Open Clean up.") }
        if disk.available < 25_000_000_000 { return Status(label: "Disk free", color: .warning, help: numbers + " Your disk is getting full.") }
        return Status(label: "Disk free", help: numbers)
    }
}
