import Foundation

/// Turns a program's raw output into text to read: without color codes, with
/// progress lines rewritten in place, and not growing without end.
public struct OutputText: Sendable {
    public private(set) var text = ""
    /// Whether the beginning was dropped to save memory.
    public private(set) var isTruncated = false
    private let limit: Int
    /// The end of the last piece, if it stopped in the middle of something.
    private var pending: [UInt8] = []

    public init(limit: Int = 200_000) {
        self.limit = limit
    }

    public mutating func append(_ data: Data) {
        var bytes = pending + data
        pending = []
        // Keep a split character or a color code for the next piece.
        let cut = Self.completeLength(of: bytes)
        pending = Array(bytes[cut...])
        bytes.removeSubrange(cut...)

        var line: [UInt8] = []
        var index = 0
        func flush() {
            text += String(decoding: line, as: UTF8.self)
            line = []
        }
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case 0x1B:
                index += Self.escapeLength(bytes[index...]) ?? 1
                continue
            case 0x0D:
                // Before a line break it means nothing. Alone, it starts the line again.
                if index + 1 < bytes.count, bytes[index + 1] == 0x0A { break }
                flush()
                if let start = text.unicodeScalars.lastIndex(of: "\n") {
                    text.unicodeScalars.removeSubrange(text.unicodeScalars.index(after: start)...)
                } else {
                    text = ""
                }
            default:
                line.append(byte)
            }
            index += 1
        }
        flush()
        trim()
    }

    private mutating func trim() {
        guard text.utf8.count > limit else { return }
        var tail = text.utf8.suffix(limit * 3 / 4)[...]
        if let newline = tail.firstIndex(of: 0x0A) { tail = tail[tail.index(after: newline)...] }
        text = String(decoding: tail, as: UTF8.self)
        isTruncated = true
    }

    /// How much of the bytes can be shown already.
    private static func completeLength(of bytes: [UInt8]) -> Int {
        if let escape = bytes.lastIndex(of: 0x1B), bytes.count - escape < 64, escapeLength(bytes[escape...]) == nil {
            return escape
        }
        if bytes.last == 0x0D { return bytes.count - 1 }
        // Back over the continuation bytes to where the last character starts.
        var start = bytes.count - 1
        while start > 0, bytes.count - start < 4, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        guard start >= 0 else { return bytes.count }
        let first = bytes[start]
        let length = first >= 0xF0 ? 4 : first >= 0xE0 ? 3 : first >= 0xC0 ? 2 : 1
        return bytes.count - start < length ? start : bytes.count
    }

    /// The length of the escape sequence at the start, or nil if it's cut off.
    private static func escapeLength(_ bytes: ArraySlice<UInt8>) -> Int? {
        let rest = bytes.dropFirst()
        guard let kind = rest.first else { return nil }
        switch kind {
        case UInt8(ascii: "["):
            guard let end = rest.dropFirst().firstIndex(where: { (0x40...0x7E).contains($0) }) else { return nil }
            return end - bytes.startIndex + 1
        case UInt8(ascii: "]"):
            // Ends with BEL, or with ESC and a backslash.
            for index in rest.indices.dropFirst() {
                if bytes[index] == 0x07 { return index - bytes.startIndex + 1 }
                if bytes[index] == 0x1B, index + 1 < bytes.endIndex { return index - bytes.startIndex + 2 }
            }
            return nil
        default:
            return 2
        }
    }
}
