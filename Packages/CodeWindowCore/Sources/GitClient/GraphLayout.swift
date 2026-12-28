/// Decides where each commit and line of the history graph goes.
///
/// The branch you're on is always the straight line on the left. Every other
/// line keeps its lane from start to end, so nothing shifts sideways while
/// scrolling.
public struct GraphLayout: Sendable, Equatable {
    /// A piece of line inside one row.
    public struct Line: Sendable, Equatable, Hashable {
        public enum Shape: Sendable {
            /// From the top of the row to the bottom.
            case through
            /// From the top of the row to the commit.
            case arriving
            /// From the commit to the bottom of the row.
            case leaving
        }
        public let lane: Int
        public let color: Int
        public let shape: Shape
    }

    public struct Row: Sendable, Equatable {
        public let lane: Int
        public let color: Int
        public let lines: [Line]
    }

    public let rows: [Row]
    /// The most lanes used by any row.
    public let width: Int

    /// - Parameters:
    ///   - commits: Newest first, each before its parents.
    ///   - head: The commit you're on, which gets the leftmost lane.
    public init(commits: [(id: String, parents: [String])], head: String?) {
        struct Lane {
            /// The commit this line is on its way to.
            var next: String
            var color: Int
        }
        var lanes: [Lane?] = head.map { [Lane(next: $0, color: 0)] } ?? []
        // The leftmost line starts at the commit you're on, not above it.
        var hasReachedHead = head == nil
        var colors = head == nil ? 0 : 1
        var rows: [Row] = []
        var width = 1

        func freeLane(_ lane: Lane) -> Int {
            // The leftmost lane stays reserved for the current branch.
            let first = head == nil ? 0 : 1
            if let index = lanes.indices.dropFirst(first).first(where: { lanes[$0] == nil }) {
                lanes[index] = lane
                return index
            }
            lanes.append(lane)
            return lanes.count - 1
        }

        for commit in commits {
            let arriving = lanes.indices.filter { lanes[$0]?.next == commit.id }
            let own: Int
            if let first = arriving.first {
                own = first
            } else {
                own = freeLane(Lane(next: commit.id, color: colors))
                colors += 1
            }
            let color = lanes[own]?.color ?? 0

            var lines: [Line] = []
            for index in lanes.indices {
                guard let lane = lanes[index] else { continue }
                let isHidden = index == 0 && !hasReachedHead
                if lane.next != commit.id {
                    if !isHidden { lines.append(Line(lane: index, color: lane.color, shape: .through)) }
                } else if arriving.contains(index), !isHidden {
                    lines.append(Line(lane: index, color: lane.color, shape: .arriving))
                }
            }
            if commit.id == head { hasReachedHead = true }
            for index in arriving { lanes[index] = nil }
            lanes[own] = nil

            for (position, parent) in commit.parents.enumerated() {
                if position == 0 {
                    // The line goes on in the same lane, even if another one
                    // is on its way to the same commit. They meet there.
                    lanes[own] = Lane(next: parent, color: color)
                    lines.append(Line(lane: own, color: color, shape: .leaving))
                } else if let index = lanes.indices.first(where: { index in
                    // Not the reserved lane while it's still hidden.
                    lanes[index]?.next == parent && (index > 0 || hasReachedHead)
                }), let lane = lanes[index] {
                    lines.append(Line(lane: index, color: lane.color, shape: .leaving))
                } else {
                    let index = freeLane(Lane(next: parent, color: colors))
                    lines.append(Line(lane: index, color: colors, shape: .leaving))
                    colors += 1
                }
            }
            while let last = lanes.last, last == nil { lanes.removeLast() }
            rows.append(Row(lane: own, color: color, lines: lines))
            width = max(width, own + 1, (lines.map(\.lane).max() ?? 0) + 1)
        }
        self.rows = rows
        self.width = width
    }
}
