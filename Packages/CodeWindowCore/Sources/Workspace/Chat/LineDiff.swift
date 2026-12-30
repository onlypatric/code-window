/// What a change to a file looks like, line by line.
public enum LineDiff {
    public struct Line: Sendable, Equatable {
        public enum Kind: Sendable { case same, removed, added, skipped }
        public let kind: Kind
        public let text: String

        public init(kind: Kind, text: String) {
            self.kind = kind
            self.text = text
        }
    }

    public static func lines(from old: String, to new: String, context: Int = 3) -> [Line] {
        let before = old.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let after = new.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var removed: Set<Int> = [], added: Set<Int> = []
        for change in after.difference(from: before) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var all: [Line] = [], i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count, removed.contains(i) {
                all.append(Line(kind: .removed, text: before[i])); i += 1
            } else if j < after.count, added.contains(j) {
                all.append(Line(kind: .added, text: after[j])); j += 1
            } else if i < before.count {
                all.append(Line(kind: .same, text: before[i])); i += 1; j += 1
            } else {
                break
            }
        }
        // Only what's near a change.
        var keep = [Bool](repeating: false, count: all.count)
        for (index, line) in all.enumerated() where line.kind != .same {
            for near in max(0, index - context)...min(all.count - 1, index + context) { keep[near] = true }
        }
        var result: [Line] = [], skipped = 0
        func gap() {
            if skipped > 0 { result.append(Line(kind: .skipped, text: "\(skipped) unchanged lines")) }
            skipped = 0
        }
        for (index, line) in all.enumerated() {
            if keep[index] { gap(); result.append(line) } else { skipped += 1 }
        }
        gap()
        return result
    }
}
