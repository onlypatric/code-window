import Darwin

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

    /// A program with everything it started.
    public static func total(of process: Int32) -> UInt64 {
        (footprint(of: process) ?? 0) + children(of: process).reduce(0) { $0 + total(of: $1) }
    }
}
