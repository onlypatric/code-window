import Foundation

/// One change to a text: the characters in `range` became `replacement`.
/// Positions count UTF-16 units, as `NSString` does.
public struct TextEdit: Sendable, Equatable {
    public var range: NSRange
    public var replacement: String

    public init(range: NSRange, replacement: String) {
        self.range = range
        self.replacement = replacement
    }
}
