import CoreGraphics
import Testing
@testable import Workspace

struct PaneTreeTests {
    private typealias Tree = PaneTree<Int>

    private func tree(_ steps: [(Int, PaneEdge, Int)]) throws -> Tree {
        try steps.reduce(Tree.pane(1)) { try #require($0.splitting($1.0, at: $1.1, adding: $1.2)) }
    }

    @Test func splitsTheSameWayStayFlat() throws {
        let result = try tree([(1, .right, 2), (2, .right, 3)])
        #expect(result == .split(.horizontal, [.pane(1), .pane(2), .pane(3)], [0.5, 0.25, 0.25]))
    }

    @Test func allowsFourEachWay() throws {
        let row = try tree([(1, .right, 2), (2, .right, 3), (3, .right, 4)])
        #expect(row.splitting(1, at: .left, adding: 5) == nil)
        #expect(row.splitting(1, at: .bottom, adding: 5) != nil)
        var column = row
        for id in 5...7 { column = try #require(column.splitting(1, at: .bottom, adding: id)) }
        #expect(column.splitting(1, at: .top, adding: 8) == nil)
        #expect(column.count(along: .vertical) == 4 && column.count(along: .horizontal) == 4)
    }

    @Test func removingCollapsesAndMerges() throws {
        let nested = try tree([(1, .right, 2), (2, .bottom, 3), (3, .right, 4)])
        #expect(nested.removing(2)?.ids == [1, 3, 4])
        // With 2 gone, 3 and 4 join the outer row.
        #expect(nested.removing(2) == .split(.horizontal, [.pane(1), .pane(3), .pane(4)], [0.5, 0.25, 0.25]))
        #expect(Tree.pane(1).removing(1) == nil)
    }

    @Test func layoutFillsTheRoom() throws {
        let result = try tree([(1, .right, 2), (2, .bottom, 3)])
            .layout(in: CGRect(x: 0, y: 0, width: 101, height: 101), spacing: 1)
        #expect(result.panes.map(\.frame) == [
            CGRect(x: 0, y: 0, width: 50, height: 101),
            CGRect(x: 51, y: 0, width: 50, height: 50),
            CGRect(x: 51, y: 51, width: 50, height: 50),
        ])
        #expect(result.dividers.map(\.path) == [[], [1]])
    }

    @Test func dividersMoveWithinLimits() throws {
        let pair = try tree([(1, .right, 2)])
        #expect(pair.moving(dividerAt: [], index: 0, to: 0.7).fractions(at: []) == [0.7, 1 - 0.7])
        #expect(pair.moving(dividerAt: [], index: 0, to: 2).fractions(at: []) == [0.92, 1 - 0.92])
        #expect(pair.moving(dividerAt: [], index: 0, to: 0.9).evening(at: []) == pair)
    }

    @Test func findsNeighbors() throws {
        let result = try tree([(1, .right, 2), (2, .bottom, 3)])
        #expect(result.neighbor(of: 1, toward: .right) == 2)
        #expect(result.neighbor(of: 3, toward: .left) == 1)
        #expect(result.neighbor(of: 3, toward: .top) == 2)
        #expect(result.neighbor(of: 1, toward: .left) == nil)
    }
}
