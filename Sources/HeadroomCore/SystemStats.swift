import Darwin
import Foundation

public enum MemoryPressure: Int32, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4
}

public struct MemorySnapshot: Sendable, Equatable {
    public var total: UInt64
    public var app: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    public var cached: UInt64
    public var swapUsed: UInt64
    public var pressure: MemoryPressure

    /// The same sum Activity Monitor calls "Memory Used".
    public var used: UInt64 { min(total, app + wired + compressed) }
    public var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
    public var free: UInt64 { total - min(total, used + cached) }

    // mach_host_self() adds a port reference on every call, so keep one.
    private static let host = mach_host_self()

    public static func read() -> MemorySnapshot? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let page = UInt64(getpagesize())
        let purgeable = UInt64(stats.purgeable_count)
        let anonymous = UInt64(stats.internal_page_count)
        var swap = xsw_usage()
        _ = readSysctl("vm.swapusage", into: &swap)
        var level: Int32 = 1
        _ = readSysctl("kern.memorystatus_vm_pressure_level", into: &level)

        return MemorySnapshot(
            total: ProcessInfo.processInfo.physicalMemory,
            app: (anonymous - min(anonymous, purgeable)) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            cached: (UInt64(stats.external_page_count) + purgeable) * page,
            swapUsed: swap.xsu_used,
            pressure: MemoryPressure(rawValue: level) ?? .normal
        )
    }

    private static func readSysctl<T: BitwiseCopyable>(_ name: String, into value: inout T) -> Bool {
        var size = MemoryLayout<T>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0
    }
}

/// How long all cores together worked and rested since the Mac started.
struct ProcessorTicks: Sendable {
    let busy: UInt32
    let idle: UInt32

    private static let host = mach_host_self()

    static func read() -> ProcessorTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks  // user, system, idle, nice
        return ProcessorTicks(busy: ticks.0 &+ ticks.1 &+ ticks.3, idle: ticks.2)
    }

    /// The counters start again at zero after some weeks, so the subtraction has to wrap too.
    func percent(since before: ProcessorTicks) -> Double? {
        let busy = Double(busy &- before.busy), idle = Double(idle &- before.idle)
        return busy + idle > 0 ? busy / (busy + idle) * 100 : nil
    }
}

public struct DiskSnapshot: Sendable, Equatable {
    public var total: UInt64
    /// What Finder shows as available. It includes space macOS can reclaim by itself.
    public var available: UInt64

    public var used: UInt64 { total - min(total, available) }
    public var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }

    public static func read() -> DiskSnapshot? {
        let volume = URL(fileURLWithPath: "/System/Volumes/Data")
        guard let values = try? volume.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]), let total = values.volumeTotalCapacity,
            let available = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskSnapshot(total: UInt64(max(0, total)), available: UInt64(max(0, available)))
    }
}
