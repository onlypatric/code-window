import Foundation

/// What changed in one file, as separate chunks.
public struct FileDiff: Equatable, Sendable {
    public struct Line: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable { case same, added, removed }
        public let id: Int
        public let kind: Kind
        /// The line's number in the new version, or in the old one if removed.
        public let number: Int
        public let text: String

        public init(id: Int, kind: Kind, number: Int, text: String) {
            self.id = id
            self.kind = kind
            self.number = number
            self.text = text
        }
    }

    public struct Chunk: Identifiable, Equatable, Sendable {
        public let id: Int
        public let lines: [Line]
        /// Exactly what Git printed, to give back to it.
        let raw: Data

        /// The same change has the same key even if others come and go.
        public var key: String { lines.filter { $0.kind != .same }.map { "\($0.kind)\($0.text)" }.joined(separator: "\n") }

        public init(id: Int, lines: [Line], raw: Data = Data()) {
            self.id = id
            self.lines = lines
            self.raw = raw
        }
    }

    public var chunks: [Chunk]
    public var isBinary = false
    /// The part before the first chunk.
    var header = Data()

    public init(chunks: [Chunk]) { self.chunks = chunks }

    /// Reads Git's output for a single file. It works on bytes, because a file
    /// can use any encoding and line endings.
    init(_ data: Data) {
        chunks = []
        var lines: [Line] = [], raw = Data(), oldNumber = 0, newNumber = 0, isInChunk = false

        func finishChunk() {
            if isInChunk { chunks.append(Chunk(id: chunks.count, lines: lines, raw: raw)) }
            lines = []
            raw = Data()
        }

        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 10).map { $0 + 1 } ?? data.endIndex
            let line = data[start..<end]
            start = end
            if line.starts(with: Data("@@ ".utf8)) {
                finishChunk()
                isInChunk = true
                raw = Data(line)
                // "@@ -12,3 +14,6 @@"
                let numbers = String(decoding: line, as: UTF8.self).split(separator: " ")
                    .dropFirst().prefix(2).map { Int($0.dropFirst().split(separator: ",")[0]) ?? 0 }
                oldNumber = numbers.first ?? 0
                newNumber = numbers.last ?? 0
                continue
            }
            guard isInChunk else {
                header += line
                if line.starts(with: Data("Binary files ".utf8)) { isBinary = true }
                continue
            }
            raw += line
            var body = line.dropFirst()
            while let last = body.last, last == 10 || last == 13 { body = body.dropLast() }
            let text = String(decoding: body, as: UTF8.self)
            switch line.first {
            case UInt8(ascii: "+"):
                lines.append(Line(id: lines.count, kind: .added, number: newNumber, text: text))
                newNumber += 1
            case UInt8(ascii: "-"):
                lines.append(Line(id: lines.count, kind: .removed, number: oldNumber, text: text))
                oldNumber += 1
            case UInt8(ascii: " "):
                lines.append(Line(id: lines.count, kind: .same, number: newNumber, text: text))
                oldNumber += 1
                newNumber += 1
            default:
                break // "\ No newline at end of file" stays in `raw`.
            }
        }
        finishChunk()
    }

    /// A patch with only some of the chunks.
    func patch(excluding keys: Set<String>) -> Data {
        chunks.filter { !keys.contains($0.key) }.reduce(into: header) { $0 += $1.raw }
    }
}
