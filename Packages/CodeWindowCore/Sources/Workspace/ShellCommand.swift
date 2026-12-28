import Foundation

/// Builds the command lines that are typed into a terminal.
public enum ShellCommand {
    /// Makes a word safe to type, whatever characters it contains. Simple
    /// words stay as they are, so the command is easy to read.
    public static func quote(_ word: String) -> String {
        let isSimple = !word.isEmpty && word.unicodeScalars.allSatisfy {
            $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "/._-+:@%,".unicodeScalars.contains($0))
        }
        if isSimple { return word }
        guard word.utf8.contains(where: { $0 < 32 || $0 == 127 }) else {
            return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        // Control characters would act as key presses, so spell them out.
        let escaped = word.unicodeScalars.map { scalar -> String in
            switch scalar {
            case "'", "\\": "\\" + String(scalar)
            case _ where scalar.value < 32 || scalar.value == 127: "\\" + octal(scalar.value)
            default: String(scalar)
            }
        }
        return "$'" + escaped.joined() + "'"
    }

    /// Always three digits, so a digit after it can't be mistaken for a part.
    private static func octal(_ value: UInt32) -> String {
        let digits = String(value, radix: 8)
        return String(repeating: "0", count: 3 - digits.count) + digits
    }

    /// The command that runs a script.
    ///
    /// An executable script with a `#!` line runs by itself. Otherwise the
    /// program from that line runs it, or the shell its name suggests.
    public static func run(
        script: URL, from directory: URL, firstLine: String, isExecutable: Bool
    ) -> String {
        var path = script.plainPath
        if script != directory, script.isInside(directory) {
            // The "./" also keeps a name like "-x.sh" from looking like an option.
            let start = directory.plainPath == "/" ? 1 : directory.plainPath.count + 1
            path = "./" + path.dropFirst(start)
        }
        let quoted = quote(path)

        if firstLine.hasPrefix("#!") {
            if isExecutable { return quoted }
            let program = firstLine.dropFirst(2).split(whereSeparator: \.isWhitespace).map { quote(String($0)) }
            if !program.isEmpty { return (program + [quoted]).joined(separator: " ") }
        }
        let shell = switch script.pathExtension.lowercased() {
        case "zsh": "zsh"
        case "bash": "bash"
        default: "sh"
        }
        return "\(shell) \(quoted)"
    }
}
