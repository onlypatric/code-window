import Foundation

/// Runs a program that reads text and writes it back changed.
public enum TextFilter {
    /// The program's output, or nil if it failed.
    @concurrent
    public static func run(
        _ input: String, through program: URL, _ arguments: [String], in directory: URL, environment: [String: String],
        allowsFailure: Bool = false
    ) async -> String? {
        apply(input, program, arguments, directory, environment, allowsFailure: allowsFailure)
    }

    static func apply(
        _ input: String, _ program: URL, _ arguments: [String], _ directory: URL, _ environment: [String: String],
        allowsFailure: Bool = false
    ) -> String? {
        let process = Process(), inward = Pipe(), outward = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = inward
        process.standardOutput = outward
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // Written from elsewhere, or a long file would fill both pipes and stop.
        let writer = inward.fileHandleForWriting
        DispatchQueue.global().async {
            try? writer.write(contentsOf: Data(input.utf8))
            try? writer.close()
        }
        let output = (try? outward.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        // Linters end with 1 when they found something.
        guard process.terminationStatus == 0 || allowsFailure && process.terminationStatus == 1,
              !output.isEmpty || input.isEmpty else { return nil }
        return String(data: output, encoding: .utf8)
    }
}
