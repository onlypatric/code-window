import Testing
import GitClient

struct GraphLayoutTests {
    @Test func aSingleBranchIsAStraightLine() {
        let layout = GraphLayout(commits: [("c", ["b"]), ("b", ["a"]), ("a", [])], head: "c")
        #expect(layout.rows.map(\.lane) == [0, 0, 0])
        #expect(layout.width == 1)
        #expect(layout.rows[0].lines.map(\.shape) == [.leaving])
        #expect(layout.rows[2].lines.map(\.shape) == [.arriving])
    }

    @Test func theCurrentBranchIsAlwaysOnTheLeft() {
        // Another branch has the newest commit.
        let layout = GraphLayout(commits: [("other", ["a"]), ("mine", ["a"]), ("a", [])], head: "mine")
        #expect(layout.rows.map(\.lane) == [1, 0, 0])
        // Nothing is drawn above the commit you're on.
        #expect(!layout.rows[0].lines.contains { $0.lane == 0 })
        // Both lines meet at the commit they share.
        #expect(layout.rows[2].lines.filter { $0.shape == .arriving }.map(\.lane) == [0, 1])
    }

    @Test func mergesOpenALaneAndCloseIt() {
        let layout = GraphLayout(
            commits: [("m", ["b", "f"]), ("f", ["a"]), ("b", ["a"]), ("a", ["z"]), ("z", [])], head: "m")
        #expect(layout.rows.map(\.lane) == [0, 1, 0, 0, 0])
        #expect(layout.rows[0].lines.filter { $0.shape == .leaving }.map(\.lane) == [0, 1])
        #expect(layout.rows[4].lines.count == 1)
        #expect(layout.width == 2)
    }

    /// Whatever the history, a line leaving one row has to enter the next one.
    @Test func linesNeverBreak() {
        var state: UInt64 = 7
        func random(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        for _ in 0..<200 {
            let count = 40
            let commits = (0..<count).map { index -> (id: String, parents: [String]) in
                var parents: [String] = []
                for _ in 0..<(1 + random(3) / 2) where index + 1 < count {
                    let parent = "\(index + 1 + random(min(6, count - index - 1)))"
                    if !parents.contains(parent) { parents.append(parent) }
                }
                return ("\(index)", parents)
            }
            let layout = GraphLayout(commits: commits, head: "\(random(count))")
            for (row, next) in zip(layout.rows, layout.rows.dropFirst()) {
                let leaving = Set(row.lines.filter { $0.shape != .arriving }.map { [$0.lane, $0.color] })
                let entering = Set(next.lines.filter { $0.shape != .leaving }.map { [$0.lane, $0.color] })
                #expect(leaving == entering)
            }
        }
    }
}
