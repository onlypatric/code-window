import GitClient
import SwiftUI
import UniformTypeIdentifiers

/// The history as a picture: every commit is a dot, every branch a line. Work
/// that isn't committed yet is the dashed dot at the top.
struct CommitGraph: View {
    @Bindable var model: GitModel

    static let changesID = "changes"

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
                        CommitSummary(commit: commit, color: GitStyle.color(palette[layout.rows[index + offset].color]), model: model)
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
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .textBackgroundColor))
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
            Text("^[\(count) file](inflect: true), not committed yet")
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

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(commit.labels) { label in
                    BranchPill(label: label, color: color, model: model)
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

/// A branch. Drag one onto another to merge it.
struct BranchPill: View {
    let label: BranchLabel
    let color: Color
    let model: GitModel
    @State private var isTargeted = false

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
        .overlay { Capsule().strokeBorder(color, lineWidth: isTargeted ? 2 : 0) }
        .scaleEffect(isTargeted ? 1.08 : 1)
        .animation(.snappy(duration: 0.15), value: isTargeted)
        .onTapGesture(count: 2) { if let branch = model.branch(label) { model.switchTo(branch) } }
        .contextMenu {
            if let branch = model.branch(label) { BranchActions(branch: branch, model: model) }
        }
        .draggable(BranchDrag(id: model.branch(label)?.id ?? ""))
        .dropDestination(for: BranchDrag.self) { items, _ in
            guard let source = model.state.branches.first(where: { $0.id == items.first?.id }),
                  let target = model.branch(label), !target.isRemote, source.id != target.id else { return false }
            model.askToMerge(source, into: target)
            return true
        } isTargeted: { isTargeted = $0 && label.place != .online }
    }
}

/// A branch on its way to another one. Its own type, so dropping any piece of
/// text does nothing.
struct BranchDrag: Codable, Transferable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "app.codewindow.branch"))
    }
}

private struct BranchActions: View {
    let branch: Branch
    let model: GitModel

    var body: some View {
        let isCurrent = !branch.isRemote && branch.name == model.state.branch
        Button("Switch to \(branch.name)") { model.switchTo(branch) }
            .disabled(isCurrent)
        if let current = model.currentBranch, !isCurrent {
            Button("Merge Into \(current.name)…") { model.askToMerge(branch, into: current) }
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
        Group {
            Button("Go Back to This Version") { model.goBack(to: commit) }
                .disabled(commit.id == model.state.head || model.state.branch == nil)
            Button("Take Back This Commit") { model.takeBack(commit) }
            Button("Branch from Here…") { model.branchRequest = .init(commit: commit) }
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
