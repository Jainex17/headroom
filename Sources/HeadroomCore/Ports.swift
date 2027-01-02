import Darwin
import Foundation

/// A program that waits for connections on a port, such as a development server.
public struct PortUser: Identifiable, Sendable {
    public let port: UInt16
    public let process: ProcessItem
    public var id: String { "\(process.id.pid) \(port)" }
}

public enum Ports {
    /// ":3000", "port 3000", or only ":" for all of them. The digits can be the start of a number.
    public static func request(_ search: String) -> String? {
        let text = search.lowercased().trimmingCharacters(in: .whitespaces)
        let rest: Substring
        if text.hasPrefix(":") { rest = text.dropFirst() } else if text.hasPrefix("port ") || text == "port" || text == "ports" { rest = text.hasPrefix("port ") ? text.dropFirst(5) : "" } else { return nil }
        let digits = rest.trimmingCharacters(in: .whitespaces)
        return digits.count <= 5 && digits.allSatisfy { $0.isASCII && $0.isNumber } ? digits : nil
    }

    /// The exact port first, then the ones that start with these digits.
    public static func matching(_ digits: String, in all: [PortUser]) -> [PortUser] {
        let fits = all.filter { digits.isEmpty || String($0.port).hasPrefix(digits) }
            .sorted { $0.port == $1.port ? $0.process.id.pid < $1.process.id.pid : $0.port < $1.port }
        return fits.filter { String($0.port) == digits } + fits.filter { String($0.port) != digits }
    }

    /// Only the user's own processes. macOS does not show the ports of others.
    public static func inUse() -> [PortUser] {
        var found: [PortUser] = []
        for pid in ProcessTable.pids() where ProcessTable.isMine(pid) {
            let ports = ProcessTable.listeningPorts(pid)
            guard !ports.isEmpty, let usage = ProcessTable.usage(pid) else { continue }
            let path = ProcessTable.path(pid), arguments = ProcessTable.arguments(pid)
            let item = ProcessItem(
                id: ProcessID(pid: pid, start: usage.ri_proc_start_abstime), name: ProcessRules.toolName(path: path, arguments: arguments), path: path,
                arguments: arguments, workingFolder: ProcessTable.workingFolder(pid), footprint: usage.ri_phys_footprint, cpu: 0)
            found += ports.map { PortUser(port: $0, process: item) }
        }
        return found
    }

    /// False once it quit. Another process with the same number does not count.
    public static func isRunning(_ item: ProcessItem) -> Bool { ProcessTable.usage(item.id.pid)?.ri_proc_start_abstime == item.id.start }
}

extension ProcessTable {
    /// A server often waits on IPv4 and IPv6 at once, which counts as one port.
    static func listeningPorts(_ pid: pid_t) -> [UInt16] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard filled > 0 else { return [] }
        var ports: Set<UInt16> = []
        for descriptor in descriptors.prefix(Int(filled) / stride) where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                info.psi.soi_kind == Int32(SOCKINFO_TCP), info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
            else { continue }
            ports.insert(UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped)
        }
        return ports.filter { $0 > 0 }.sorted()
    }
}
