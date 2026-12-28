import CoreGraphics

/// A side of a pane.
public enum PaneEdge: Sendable, CaseIterable {
    case left, right, top, bottom

    var axis: PaneAxis { self == .left || self == .right ? .horizontal : .vertical }
    var isBefore: Bool { self == .left || self == .top }
}

/// Which way a split's children are lined up.
public enum PaneAxis: Sendable {
    /// Side by side.
    case horizontal
    /// One above the other.
    case vertical
}

/// How a window is divided into panes: splits inside splits, with each
/// child taking a fraction of the room.
public indirect enum PaneTree<ID: Hashable & Sendable>: Equatable, Sendable {
    case pane(ID)
    case split(PaneAxis, [PaneTree], [Double])

    /// The most panes there can be side by side, or above one another.
    public static var limit: Int { 4 }
    /// The smallest share a child can be dragged to.
    static var minimumFraction: Double { 0.08 }

    /// The panes in reading order.
    public var ids: [ID] {
        switch self {
        case .pane(let id): [id]
        case .split(_, let children, _): children.flatMap(\.ids)
        }
    }

    /// How many panes there are along an axis, at most.
    public func count(along axis: PaneAxis) -> Int {
        switch self {
        case .pane: 1
        case .split(let direction, let children, _):
            direction == axis
                ? children.reduce(0) { $0 + $1.count(along: axis) }
                : children.map { $0.count(along: axis) }.max() ?? 0
        }
    }

    /// A tree with a new pane beside another, or nil if that's one too many.
    public func splitting(_ target: ID, at edge: PaneEdge, adding new: ID) -> PaneTree? {
        let result = inserting(new, beside: target, at: edge)
        guard result != self, result.count(along: edge.axis) <= Self.limit else { return nil }
        return result
    }

    private func inserting(_ new: ID, beside target: ID, at edge: PaneEdge) -> PaneTree {
        switch self {
        case .pane(let id):
            guard id == target else { return self }
            let pair: [PaneTree] = edge.isBefore ? [.pane(new), self] : [self, .pane(new)]
            return .split(edge.axis, pair, [0.5, 0.5])
        case .split(let axis, var children, var fractions):
            // Beside a child of a split that already runs this way, the new
            // pane is one more child, taking half of its neighbor's room.
            if axis == edge.axis, let index = children.firstIndex(of: .pane(target)) {
                fractions[index] /= 2
                fractions.insert(fractions[index], at: index)
                children.insert(.pane(new), at: edge.isBefore ? index : index + 1)
                return .split(axis, children, fractions)
            }
            return .split(axis, children.map { $0.inserting(new, beside: target, at: edge) }, fractions)
        }
    }

    /// The tree without a pane, or nil if it was the only one.
    public func removing(_ target: ID) -> PaneTree? {
        switch self {
        case .pane(let id):
            return id == target ? nil : self
        case .split(let axis, let children, let fractions):
            var kept: [PaneTree] = [], shares: [Double] = []
            for (child, share) in zip(children, fractions) {
                guard let child = child.removing(target) else { continue }
                // A split left inside one running the same way becomes part of it.
                if case .split(axis, let inner, let innerShares) = child {
                    kept += inner
                    shares += innerShares.map { $0 * share }
                } else {
                    kept.append(child)
                    shares.append(share)
                }
            }
            if kept.count <= 1 { return kept.first }
            let total = shares.reduce(0, +)
            return .split(axis, kept, shares.map { $0 / total })
        }
    }

    // MARK: Layout

    /// The line between two children of a split, which can be dragged.
    public struct Divider: Equatable, Sendable {
        /// The split, as child indexes from the root.
        public var path: [Int]
        /// The divider comes after the child with this index.
        public var index: Int
        public var axis: PaneAxis
        public var frame: CGRect
        /// The length that the split's fractions share.
        public var length: CGFloat
    }

    /// Where every pane and divider goes in some room.
    public func layout(in bounds: CGRect, spacing: CGFloat) -> (panes: [(id: ID, frame: CGRect)], dividers: [Divider]) {
        var panes: [(id: ID, frame: CGRect)] = []
        var dividers: [Divider] = []
        func place(_ tree: PaneTree, in bounds: CGRect, path: [Int]) {
            switch tree {
            case .pane(let id):
                panes.append((id, bounds))
            case .split(let axis, let children, let fractions):
                let isWide = axis == .horizontal
                let length = max(0, (isWide ? bounds.width : bounds.height) - spacing * CGFloat(children.count - 1))
                var position = isWide ? bounds.minX : bounds.minY
                for (index, child) in children.enumerated() {
                    // Whole points, so lines and text stay sharp.
                    let size = index == children.count - 1
                        ? (isWide ? bounds.maxX : bounds.maxY) - position
                        : (length * fractions[index]).rounded()
                    let frame = isWide
                        ? CGRect(x: position, y: bounds.minY, width: size, height: bounds.height)
                        : CGRect(x: bounds.minX, y: position, width: bounds.width, height: size)
                    place(child, in: frame, path: path + [index])
                    position += size
                    if index < children.count - 1 {
                        let line = isWide
                            ? CGRect(x: position, y: bounds.minY, width: spacing, height: bounds.height)
                            : CGRect(x: bounds.minX, y: position, width: bounds.width, height: spacing)
                        dividers.append(Divider(path: path, index: index, axis: axis, frame: line, length: length))
                        position += spacing
                    }
                }
            }
        }
        place(self, in: bounds, path: [])
        return (panes, dividers)
    }

    /// The fractions of the split at a path.
    public func fractions(at path: [Int]) -> [Double] {
        guard case .split(_, let children, let fractions) = self else { return [] }
        guard let first = path.first else { return fractions }
        return children.indices.contains(first) ? children[first].fractions(at: Array(path.dropFirst())) : []
    }

    /// Replaces the fractions of the split at a path.
    private func setting(_ new: [Double], at path: [Int]) -> PaneTree {
        guard case .split(let axis, var children, let fractions) = self else { return self }
        guard let first = path.first else {
            return new.count == children.count ? .split(axis, children, new) : self
        }
        guard children.indices.contains(first) else { return self }
        children[first] = children[first].setting(new, at: Array(path.dropFirst()))
        return .split(axis, children, fractions)
    }

    /// Moves a divider so the child before it takes `share` of the split,
    /// taking the difference from the child after it.
    public func moving(dividerAt path: [Int], index: Int, to share: Double) -> PaneTree {
        var fractions = fractions(at: path)
        guard fractions.indices.contains(index + 1) else { return self }
        let both = fractions[index] + fractions[index + 1]
        let smallest = min(Self.minimumFraction, both / 2)
        fractions[index] = min(max(share, smallest), both - smallest)
        fractions[index + 1] = both - fractions[index]
        return setting(fractions, at: path)
    }

    /// Gives every child of a split the same room.
    public func evening(at path: [Int]) -> PaneTree {
        let count = fractions(at: path).count
        return count > 0 ? setting(Array(repeating: 1 / Double(count), count: count), at: path) : self
    }

    /// The closest pane on one side of another.
    public func neighbor(of target: ID, toward edge: PaneEdge) -> ID? {
        let panes = layout(in: CGRect(x: 0, y: 0, width: 1000, height: 1000), spacing: 0).panes
        guard let from = panes.first(where: { $0.id == target })?.frame else { return nil }
        func gap(_ frame: CGRect) -> CGFloat? {
            let distance: CGFloat = switch edge {
            case .left: from.minX - frame.maxX
            case .right: frame.minX - from.maxX
            case .top: from.minY - frame.maxY
            case .bottom: frame.minY - from.maxY
            }
            // It has to be beside this pane, not just further over.
            let overlap = edge.axis == .horizontal
                ? min(frame.maxY, from.maxY) - max(frame.minY, from.minY)
                : min(frame.maxX, from.maxX) - max(frame.minX, from.minX)
            return distance >= -1 && overlap > 1 ? distance : nil
        }
        return panes.compactMap { pane in gap(pane.frame).map { (pane.id, $0) } }.min { $0.1 < $1.1 }?.0
    }
}
