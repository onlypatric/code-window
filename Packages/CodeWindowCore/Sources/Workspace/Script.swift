import Foundation

/// A program to run for its output, without a terminal.
public struct Script: Sendable, Equatable {
    public enum Language: String, CaseIterable, Sendable {
        case bash, python, node

        public var displayName: String {
            switch self {
            case .bash: "Bash"
            case .python: "Python"
            case .node: "Node"
            }
        }
    }

    /// An absolute path. Programs found on `PATH` are started through `env`.
    public var executable: String
    public var arguments: [String]
    public var directory: URL
    /// What to call it on screen.
    public var title: String

    public init(executable: String, arguments: [String], directory: URL, title: String) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
        self.title = title
    }

    /// Code typed in by hand.
    public static func code(
        _ code: String, _ language: Language, in directory: URL, project: URL, interpreter: URL? = nil
    ) -> Script {
        let title = String(code.drop(while: \.isWhitespace).prefix { !$0.isNewline }.prefix(60))
        return switch language {
        case .bash:
            Script(executable: "/bin/bash", arguments: ["-c", code], directory: directory, title: title)
        case .python:
            python(["-c", code], near: directory, project: project, in: directory, title: title, interpreter: interpreter)
        case .node:
            Script(executable: "/usr/bin/env", arguments: ["node", "-e", code], directory: directory, title: title)
        }
    }

    /// Runs a file from the project's folder, or nil if it isn't a script.
    public static func file(
        _ url: URL, firstLine: String, isExecutable: Bool, project: URL, interpreter: URL? = nil
    ) -> Script? {
        let directory = url.isInside(project) ? project : url.deletingLastPathComponent()
        let path = url.plainPath, title = url.lastPathComponent
        let kind = url.pathExtension.lowercased()

        if kind == "py" {
            return python([path], near: url.deletingLastPathComponent(), project: project, in: directory, title: title, interpreter: interpreter)
        }
        if ["js", "mjs", "cjs", "ts", "mts", "cts"].contains(kind) {
            return Script(executable: "/usr/bin/env", arguments: ["node", path], directory: directory, title: title)
        }
        if firstLine.hasPrefix("#!") {
            if isExecutable { return Script(executable: path, arguments: [], directory: directory, title: title) }
            let words = firstLine.dropFirst(2).split(whereSeparator: \.isWhitespace).map(String.init)
            if let program = words.first, program.hasPrefix("/") {
                return Script(executable: program, arguments: words.dropFirst() + [path], directory: directory, title: title)
            }
        }
        let shell: String? = switch kind {
        case "zsh": "/bin/zsh"
        case "bash": "/bin/bash"
        case "sh", "command": "/bin/sh"
        default: nil
        }
        return shell.map { Script(executable: $0, arguments: [path], directory: directory, title: title) }
    }

    /// Runs pytest on the project, a file in it, or one test of a file.
    public static func tests(_ file: URL?, test: String? = nil, project: URL, interpreter: URL? = nil) -> Script {
        var target: [String] = []
        if let file { target = [file.plainPath + (test.map { "::" + $0 } ?? "")] }
        let title = "pytest " + (test ?? file?.lastPathComponent ?? "")
        return python(["-m", "pytest"] + target, near: file?.deletingLastPathComponent() ?? project, project: project,
                      in: project, title: title.trimmingCharacters(in: .whitespaces), interpreter: interpreter)
    }

    /// Runs Vitest on every configuration of a package, or on the ones that
    /// include a file. A plain `vitest run` only reads the first, so tests that
    /// belong to another never run.
    public static func vitest(_ file: URL?, test: String? = nil, package: URL) -> Script {
        // `$1` is the file and `$2` the test.
        let code = """
            found=0; status=0
            for config in vitest.config.* vitest.*.config.*; do
              [ -e "$config" ] || config=""
              if [ -n "$1" ]; then
                node "$0" list --filesOnly ${config:+-c "$config"} "$1" 2>/dev/null | grep -qF "${1##*/}" || continue
              fi
              found=1
              echo "== ${config:-vitest}"
              node "$0" run ${config:+-c "$config"} ${1:+"$1"} ${2:+-t "$2"} || status=1
              [ -n "$1" ] && break
            done
            if [ $found = 0 ]; then echo "No Vitest configuration includes this file, so it never runs."; exit 1; fi
            exit $status
            """
        let title = "vitest " + (test ?? file?.lastPathComponent ?? "")
        return Script(
            executable: "/bin/bash", arguments: ["-c", code, vitestProgram(from: package), file?.plainPath ?? "", test.map(escaped) ?? ""],
            directory: package, title: title.trimmingCharacters(in: .whitespaces))
    }

    /// Lists the test files that no Vitest configuration includes.
    public static func unrunTests(package: URL) -> Script {
        let code = #"""
            listed=$(mktemp); trap 'rm -f "$listed"' EXIT
            found=0
            for config in vitest.config.* vitest.*.config.*; do
              [ -e "$config" ] || continue
              found=1
              node "$0" list --filesOnly -c "$config" >> "$listed" || { echo "Couldn’t list the tests of $config, with Node $(node --version)."; exit 1; }
            done
            [ $found = 1 ] || node "$0" list --filesOnly >> "$listed" || exit 1
            here=$(pwd -P)
            missing=$(comm -23 \
              <(git ls-files -co --exclude-standard | grep -E '\.(test|spec)\.[cm]?[jt]sx?$' | sort -u) \
              <(sed -e 's/^\[[^]]*\] //' -e "s|^$here/||" "$listed" | sort -u))
            if [ -z "$missing" ]; then echo "Every test file is in a configuration."; else
              echo "$missing"; echo; echo "$(echo "$missing" | wc -l | tr -d ' ') test files never run."; fi
            """#
        return Script(executable: "/bin/bash", arguments: ["-c", code, vitestProgram(from: package)], directory: package, title: "tests that never run")
    }

    /// The nearest installed Vitest, which a monorepo keeps higher up.
    public static func vitestProgram(from package: URL) -> String {
        var folder = package
        while folder.pathComponents.count > 1 {
            let file = folder.appending(path: "node_modules/vitest/vitest.mjs", directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: file.plainPath) { return file.plainPath }
            folder = folder.deletingLastPathComponent()
        }
        return "node_modules/vitest/vitest.mjs"
    }

    /// `-t` takes a pattern.
    private static func escaped(_ name: String) -> String {
        String(name.flatMap { "\\^$.|?*+()[]{}".contains($0) ? ["\\", $0] : [$0] })
    }

    /// Uses the virtual environment nearest to a folder, up to the project's.
    private static func python(
        _ arguments: [String], near folder: URL, project: URL, in directory: URL, title: String, interpreter: URL?
    ) -> Script {
        // Unbuffered, so output shows as it's printed.
        // One chosen by hand wins over the nearest one.
        if let interpreter = interpreter ?? ShellCommand.virtualPython(near: folder, project: project) {
            return Script(executable: interpreter.plainPath, arguments: ["-u"] + arguments, directory: directory, title: title)
        }
        return Script(executable: "/usr/bin/env", arguments: ["python3", "-u"] + arguments, directory: directory, title: title)
    }
}
