import Foundation
import os

/// When the steps of a launch happened, counted from the start of the process,
/// so slowdowns get noticed. Each step is noted once. It goes to the log in
/// debug builds, and to standard error when `CODE_WINDOW_TIMING` is set.
public enum LaunchTiming {
    private static let noted = OSAllocatedUnfairLock(initialState: Set<String>())
    private static let prints = ProcessInfo.processInfo.environment["CODE_WINDOW_TIMING"] != nil

    public static func mark(_ step: String) {
        #if !DEBUG
        guard prints else { return }
        #endif
        guard noted.withLock({ $0.insert(step).inserted }), let start else { return }
        let milliseconds = Int((Date().timeIntervalSince1970 - start) * 1000)
        Logger(subsystem: "app.codewindow", category: "launch").info("\(step, privacy: .public) \(milliseconds) ms")
        if prints { FileHandle.standardError.write(Data("launch: \(step) \(milliseconds) ms\n".utf8)) }
    }

    private static let start: TimeInterval? = {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000
    }()
}
