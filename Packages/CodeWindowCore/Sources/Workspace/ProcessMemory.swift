import Foundation

/// How much memory programs use, as Activity Monitor counts it.
public enum ProcessMemory {
    /// One program, in bytes. Nil if it's gone or belongs to someone else.
    public static func footprint(of process: Int32) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    public static func children(of process: Int32) -> [Int32] {
        var buffer = [Int32](repeating: 0, count: 512)
        let count = proc_listchildpids(process, &buffer, Int32(buffer.count * MemoryLayout<Int32>.size))
        return count > 0 ? Array(buffer.prefix(Int(count))).filter { $0 > 0 } : []
    }

    /// What the whole Mac is using, as Activity Monitor's "Memory Used".
    public static func system() -> (used: UInt64, total: UInt64) {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard result == KERN_SUCCESS else { return (0, total) }
        let pages = UInt64(info.internal_page_count) - UInt64(min(info.purgeable_count, info.internal_page_count))
            + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        return (pages * UInt64(getpagesize()), total)
    }

    /// A program with everything it started.
    public static func total(of process: Int32) -> UInt64 {
        (footprint(of: process) ?? 0) + children(of: process).reduce(0) { $0 + total(of: $1) }
    }
}
