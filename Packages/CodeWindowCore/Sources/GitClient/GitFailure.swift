import Foundation

/// Why something didn't work, as a kind the app can explain and help with.
public struct GitFailure: Error, Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// The server has commits that aren't here.
        case serverIsAhead
        /// The server didn't accept who you are.
        case loginRefused
        /// This Mac has never talked to this server before.
        case unknownServer
        case serverUnreachable
        /// The server doesn't let anyone push to this branch.
        case protectedBranch
        /// Git doesn't know the person's name and email.
        case unknownPerson
        /// Uncommitted changes in these files are in the way.
        case changesInTheWay([String])
        /// Another Git command is running, or one crashed.
        case locked
        case nameTaken
        case invalidName
        /// A program the project runs before committing said no.
        case hookRefused
        case nothingToCommit
        /// The repository or files changed after the action being undone.
        case changedSince
        case other
    }

    public let reason: Reason
    /// What Git itself said.
    public let details: String

    public init(_ reason: Reason, details: String = "") {
        self.reason = reason
        self.details = details
    }

    init(_ output: Git.Output) {
        let details = (output.errorText + (output.errorText.isEmpty ? output.text : ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(Self.reason(for: details + "\n" + output.text), details: details)
    }

    static func reason(for text: String) -> Reason {
        func says(_ phrases: String...) -> Bool { phrases.contains { text.localizedCaseInsensitiveContains($0) } }

        if text.contains("would be overwritten by") {
            let lines = text.components(separatedBy: "\n")
            return .changesInTheWay(lines
                .filter { $0.hasPrefix("\t") || $0.hasPrefix("  ") }
                .map { $0.trimmingCharacters(in: .whitespaces) })
        }
        if says("index.lock", "cannot lock ref", "Another git process") { return .locked }
        if says("Please tell me who you are", "unable to auto-detect email", "empty ident name") { return .unknownPerson }
        if says("protected branch", "pre-receive hook declined") { return .protectedBranch }
        if says("(fetch first)", "(non-fast-forward)") { return .serverIsAhead }
        if says("Host key verification failed", "authenticity of host") { return .unknownServer }
        if says("Permission denied", "Authentication failed", "could not read Username", "could not read Password",
                "terminal prompts disabled", "Repository not found", "The requested URL returned error: 403") {
            return .loginRefused
        }
        if says("Could not resolve host", "Connection refused", "timed out", "Network is unreachable",
                "No route to host", "Failed to connect", "unable to access") { return .serverUnreachable }
        if says("already exists") { return .nameTaken }
        if says("is not a valid branch name") { return .invalidName }
        if says("nothing to commit", "nothing added to commit") { return .nothingToCommit }
        return .other
    }
}
