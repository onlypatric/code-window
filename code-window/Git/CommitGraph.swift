import GitClient
import SwiftUI

/// The history as a picture: every commit is a dot, every branch a line. Work
/// that isn't committed yet is the dashed dot at the top.
struct CommitGraph: View {
    @Bindable var model: GitModel
    @State private var drag = BranchDrag()

    static let changesID = "changes"
    fileprivate static let space = "graph"
    private static let topPadding: CGFloat = 6

    var body: some View {
        let commits = model.state.commits, headID = model.state.head, changeCount = model.state.changes.count
        let layout = GraphLayout(
            commits: (changeCount > 0 ? [(id: Self.changesID, parents: headID.map { [$0] } ?? [])] : [])
                + commits.map { (id: $0.id, parents: $0.parents) },
            head: changeCount > 0 ? Self.changesID : headID)
        let offset = changeCount > 0 ? 1 : 0
        let palette = Self.palette(layout, commits: commits, offset: offset)
        let graphWidth = CGFloat(layout.width) * GitStyle.laneWidth + 14

        ScrollView {
            LazyVStack(spacing: 0) {
                if changeCount > 0 {
                    GraphRow(row: layout.rows[0], palette: palette, graphWidth: graphWidth, dot: .changes, isSelected: model.selection == nil) {
                        ChangesSummary(count: changeCount)
                    }
                    .onTapGesture { model.selection = nil }
                }
                ForEach(Array(commits.enumerated()), id: \.element.id) { index, commit in
                    GraphRow(
                        row: layout.rows[index + offset], palette: palette, graphWidth: graphWidth,
                        dot: commit.id == headID ? .current : commit.isMerge ? .merge : .commit,
                        isSelected: model.selection == commit.id
                    ) {
                        CommitSummary(commit: commit, color: GitStyle.color(palette[layout.rows[index + offset].color]), model: model, drag: drag,
                                      onDrag: move, onDrop: drop)
                    }
                    .onTapGesture { model.selection = commit.id }
                    .contextMenu { CommitActions(commit: commit, model: model) }
                }
                if model.state.hasMore {
                    Button("Show Older Commits") { model.showOlder() }
                        .buttonStyle(.link)
                        .padding(12)
                }
            }
            .padding(.vertical, Self.topPadding)
            .overlay { DragHint(drag: drag) }
            .coordinateSpace(.named(Self.space))
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// The branch whose row is at a height in the list. The whole row counts,
    /// which is easier to hit than the small label.
    private func branch(at y: CGFloat, except source: Branch) -> Branch? {
        let index = Int(((y - Self.topPadding) / GitStyle.rowHeight).rounded(.down)) - (model.state.changes.isEmpty ? 0 : 1)
        // Your uncommitted changes belong to the branch you're on.
        if index == -1 { return model.currentBranch.flatMap { $0.name == source.name ? nil : $0 } }
        guard model.state.commits.indices.contains(index) else { return nil }
        return model.state.commits[index].labels.lazy.compactMap { model.branch($0) }
            .first { !$0.isRemote && $0.name != source.name }
    }

    private func move(_ source: Branch, to location: CGPoint) {
        drag.source = source
        drag.location = location
        let target = branch(at: location.y, except: source)
        if target != drag.target { drag.target = target }
    }

    private func drop() {
        if let source = drag.source, let target = drag.target { model.askToMerge(source, into: target) }
        drag.source = nil
        drag.target = nil
    }
}

extension CommitGraph {
    /// Chooses a color for every line. A branch's name decides, so it keeps
    /// its color whatever happens around it.
    static func palette(_ layout: GraphLayout, commits: [CommitItem], offset: Int) -> [Int] {
        var palette = [0]
        for (index, row) in layout.rows.enumerated() {
            for color in ([row.color] + row.lines.map(\.color)).sorted() where color >= palette.count {
                // The line may start above its newest commit, at a merge.
                let tip = layout.rows[index...].firstIndex { $0.color == color }
                let name = tip.flatMap { $0 >= offset ? commits[$0 - offset].labels.first?.name : nil }
                var choice = name.map { 1 + $0.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 1009 } % GitStyle.otherCount } ?? color
                if choice == palette.last { choice += 1 }
                while palette.count < color { palette.append(palette.count) }
                palette.append(choice)
            }
        }
        return palette
    }
}

/// One commit: its piece of the drawing, and what it says beside it.
private struct GraphRow<Content: View>: View {
    enum Dot { case changes, current, commit, merge }

    let row: GraphLayout.Row
    let palette: [Int]
    let graphWidth: CGFloat
    let dot: Dot
    let isSelected: Bool
    @ViewBuilder let content: Content
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            GraphPiece(row: row, palette: palette, isDashed: dot == .changes)
                .overlay(alignment: .topLeading) {
                    DotView(dot: dot, color: GitStyle.color(palette[row.color]))
                        .position(x: GraphPiece.x(row.lane), y: GitStyle.rowHeight / 2)
                }
                .frame(width: graphWidth)
                .accessibilityHidden(true)
            content
        }
        .frame(height: GitStyle.rowHeight)
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .background {
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.fill.quaternary))
                .opacity(isSelected || isHovering ? 1 : 0)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        }
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The lines that pass through one row.
private struct GraphPiece: View {
    let row: GraphLayout.Row
    let palette: [Int]
    /// The line down from uncommitted work is dashed, because it isn't history yet.
    let isDashed: Bool

    static func x(_ lane: Int) -> CGFloat { 14 + CGFloat(lane) * GitStyle.laneWidth }

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            let dot = CGPoint(x: Self.x(row.lane), y: middle)
            // The commit's own line is drawn last, on top.
            for line in row.lines.sorted(by: { ($0.lane == row.lane ? 1 : 0) < ($1.lane == row.lane ? 1 : 0) }) {
                let x = Self.x(line.lane)
                var path = Path()
                switch line.shape {
                case .through:
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                case .arriving:
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addCurve(to: dot, control1: CGPoint(x: x, y: middle * 0.75), control2: CGPoint(x: dot.x, y: middle * 0.25))
                case .leaving:
                    path.move(to: dot)
                    path.addCurve(
                        to: CGPoint(x: x, y: size.height),
                        control1: CGPoint(x: dot.x, y: middle + middle * 0.75),
                        control2: CGPoint(x: x, y: middle + middle * 0.25))
                }
                let isOwnDash = isDashed && line.lane == row.lane
                context.stroke(
                    path, with: .color(GitStyle.color(palette[line.color]).opacity(isOwnDash ? 0.6 : 1)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: isOwnDash ? .butt : .round, dash: isOwnDash ? [4, 3] : []))
            }
        }
    }
}

private struct DotView: View {
    let dot: GraphRowDot
    let color: Color

    typealias GraphRowDot = GraphRow<EmptyView>.Dot

    init<Content>(dot: GraphRow<Content>.Dot, color: Color) {
        self.dot = switch dot {
        case .changes: .changes
        case .current: .current
        case .commit: .commit
        case .merge: .merge
        }
        self.color = color
    }

    private let background = Color(nsColor: .textBackgroundColor)

    var body: some View {
        switch dot {
        case .changes:
            Circle()
                .fill(background)
                .strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [3, 2.4]))
                .frame(width: 17, height: 17)
        case .current:
            // The ring says "you are here".
            Circle().fill(color)
                .frame(width: 11, height: 11)
                .padding(3)
                .background(background, in: .circle)
                .padding(2)
                .background(color, in: .circle)
        case .commit:
            Circle().fill(color)
                .frame(width: 11, height: 11)
                .padding(2)
                .background(background, in: .circle)
        case .merge:
            Circle().fill(background)
                .strokeBorder(color, lineWidth: 2.5)
                .frame(width: 12, height: 12)
        }
    }
}

private struct ChangesSummary: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Your changes")
                .fontWeight(.semibold)
            Text("\(Count.files(count)), not committed yet")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
    }
}

private struct CommitSummary: View {
    let commit: CommitItem
    let color: Color
    let model: GitModel
    let drag: BranchDrag
    let onDrag: (Branch, CGPoint) -> Void
    let onDrop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(commit.labels) { label in
                    BranchPill(label: label, color: color, model: model, isTarget: isTarget(label), onDrag: onDrag, onDrop: onDrop)
                }
                Text(verbatim: commit.title)
                    .foregroundStyle(commit.isMerge ? .secondary : .primary)
            }
            Text("\(commit.author), \(commit.date, format: .relative(presentation: .named))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        Spacer(minLength: 8)
        if commit.isOnlyHere {
            Image(systemName: "laptopcomputer")
                .imageScale(.small)
                .foregroundStyle(.tertiary)
                .help("Only on this Mac until you push")
                .accessibilityLabel("Only on this Mac")
        }
        PersonBadge(name: commit.author)
    }
}

extension CommitSummary {
    fileprivate func isTarget(_ label: BranchLabel) -> Bool {
        label.place != .online && drag.target?.name == label.name
    }
}

/// A branch. Drag one onto another to merge it.
struct BranchPill: View {
    let label: BranchLabel
    let color: Color
    let model: GitModel
    let isTarget: Bool
    let onDrag: (Branch, CGPoint) -> Void
    let onDrop: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: label.place == .online ? "cloud" : "arrow.triangle.branch")
                .imageScale(.small)
            Text(verbatim: label.name)
                .fontWeight(.medium)
            if label.place == .both {
                Image(systemName: "checkmark.icloud")
                    .imageScale(.small)
                    .help("Also on \(model.serverName)")
            }
        }
        .font(.caption)
        .foregroundStyle(label.isCurrent ? .white : color)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(label.isCurrent ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.15)), in: .capsule)
        .overlay { Capsule().strokeBorder(color, lineWidth: isTarget ? 2 : 0) }
        .scaleEffect(isTarget ? 1.12 : 1)
        .animation(.snappy(duration: 0.15), value: isTarget)
        .contentShape(.capsule)
        .contextMenu {
            if let branch = model.branch(label) { BranchActions(branch: branch, model: model) }
        }
        .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(CommitGraph.space))
            .onChanged { value in
                if let branch = model.branch(label), model.state.operation == nil { onDrag(branch, value.location) }
            }
            .onEnded { _ in onDrop() })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if let branch = model.branch(label) { model.switchTo(branch) }
        })
        .help(label.isCurrent ? "You’re working on this branch" : "Double-click to work on \(label.name). Drag it onto another branch to merge it.")
    }
}

/// A branch being dragged onto another one.
///
/// This is an ordinary mouse gesture rather than the system's drag and drop,
/// so it can say what letting go will do. Branches can't leave the window.
@Observable
final class BranchDrag {
    var source: Branch?
    var target: Branch?
    var location = CGPoint.zero
}

/// The branch under the pointer, and what letting go would do.
private struct DragHint: View {
    let drag: BranchDrag

    var body: some View {
        if let source = drag.source {
            HStack(spacing: 6) {
                Image(systemName: drag.target == nil ? "arrow.triangle.branch" : "arrow.triangle.merge")
                if let target = drag.target {
                    Text("Merge \(source.name) into \(target.name)")
                } else {
                    Text("\(source.name): drop it on another branch to merge")
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(drag.target == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(drag.target == nil ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.tint), in: .capsule)
            .shadow(radius: 6, y: 2)
            .fixedSize()
            .position(x: drag.location.x + 60, y: drag.location.y - 24)
            .allowsHitTesting(false)
        }
    }
}

private struct BranchActions: View {
    let branch: Branch
    let model: GitModel

    var body: some View {
        let isCurrent = !branch.isRemote && branch.name == model.state.branch
        Button("Work on \(branch.name)") { model.switchTo(branch) }
            .disabled(isCurrent)
        if let current = model.currentBranch, !isCurrent {
            Button("Merge \(branch.name) Into \(current.name)…") { model.askToMerge(branch, into: current) }
        }
        if !branch.isRemote {
            Divider()
            Button("Delete", role: .destructive) { model.delete(branch) }
                .disabled(isCurrent)
        }
    }
}

/// What can be done with a commit, in its menu and beside its details.
struct CommitActions: View {
    let commit: CommitItem
    let model: GitModel

    var body: some View {
        let isOwn = model.ownHistory.contains(commit.id)
        Group {
            if let home = model.home(of: commit) {
                Button("Work on \(home.name)") { model.switchTo(home) }
                if let current = model.currentBranch, !isOwn {
                    Button("Merge \(home.name) Into \(current.name)…") { model.askToMerge(home, into: current) }
                }
                Divider()
            }
            // These change the current branch, so they only make sense for
            // commits that are in it.
            if isOwn {
                Button("Go Back to This Version") { model.goBack(to: commit) }
                    .disabled(commit.id == model.state.head || model.state.branch == nil)
                Button("Take Back Only This") { model.takeBack(commit) }
            }
            Button("Try Something New from Here…") { model.branchRequest = .init(commit: commit) }
            if model.canMove(commit) {
                Button("Move to a New Branch…") { model.branchRequest = .init(commit: commit, movesCommits: true) }
            }
        }
        .disabled(model.activity != nil || model.state.operation != nil)
        Divider()
        Button("Copy ID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(commit.id, forType: .string)
        }
    }
}
