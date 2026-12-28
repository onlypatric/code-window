import GitClient
import SwiftUI

/// What a merge will do, shown before it happens.
struct MergeSheet: View {
    let source: String
    let target: String
    let commits: [CommitItem]
    /// Files both branches changed in the same place.
    let conflicts: [String]
    var onCancel: () -> Void = {}
    var onMerge: () -> Void = {}

    var body: some View {
        VStack(spacing: 18) {
            MergePicture(source: source, target: target, commitCount: commits.count)
                .frame(height: 130)

            VStack(spacing: 4) {
                Text("Merge \(source) into \(target)?")
                    .font(.title2.weight(.semibold))
                Text("\(target) gets ^[\(commits.count) commit](inflect: true). \(source) stays as it is.")
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(commits.prefix(5)) { commit in
                    HStack(spacing: 8) {
                        Circle().fill(.purple).frame(width: 7, height: 7)
                        Text(verbatim: commit.title).lineLimit(1)
                        Spacer()
                        PersonBadge(name: commit.author)
                    }
                }
                if commits.count > 5 {
                    Text("And \(commits.count - 5) more").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(.fill.quinary, in: .rect(cornerRadius: 12))

            if conflicts.isEmpty {
                Label("No conflicts. This will go smoothly.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label {
                    Text("Both changed ^[\(conflicts.count) file](inflect: true) in the same place. You’ll choose what to keep.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .foregroundStyle(.orange)
                .help(Text(verbatim: conflicts.joined(separator: "\n")))
            }

            HStack {
                Button(action: onCancel) { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button(action: onMerge) { Text("Merge").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 460)
    }
}

/// Two lines becoming one, with the names of the real branches.
private struct MergePicture: View {
    let source: String
    let target: String
    let commitCount: Int

    var body: some View {
        Canvas { context, size in
            let top = size.height * 0.28, bottom = size.height * 0.76
            let start = size.width * 0.12, end = size.width * 0.88
            let fork = size.width * 0.26, join = size.width * 0.74

            var main = Path()
            main.move(to: CGPoint(x: start, y: bottom))
            main.addLine(to: CGPoint(x: end, y: bottom))
            context.stroke(main, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

            var branch = Path()
            branch.move(to: CGPoint(x: fork, y: bottom))
            branch.addCurve(to: CGPoint(x: fork + 46, y: top),
                            control1: CGPoint(x: fork + 24, y: bottom), control2: CGPoint(x: fork + 20, y: top))
            branch.addLine(to: CGPoint(x: join - 46, y: top))
            context.stroke(branch, with: .color(.purple), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

            // The part that doesn't exist yet.
            var merge = Path()
            merge.move(to: CGPoint(x: join - 46, y: top))
            merge.addCurve(to: CGPoint(x: join, y: bottom),
                           control1: CGPoint(x: join - 20, y: top), control2: CGPoint(x: join - 24, y: bottom))
            context.stroke(merge, with: .color(.purple), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [1, 7]))

            func dot(_ x: CGFloat, _ y: CGFloat, _ color: Color, radius: CGFloat = 6) {
                let circle = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                context.fill(circle, with: .color(color))
            }
            dot(fork, bottom, .accentColor)
            let count = min(max(commitCount, 1), 4)
            for index in 0..<count {
                let space = (join - fork - 92) / CGFloat(max(count - 1, 1))
                dot(count == 1 ? (fork + join) / 2 : fork + 46 + space * CGFloat(index), top, .purple)
            }
            let ring = Path(ellipseIn: CGRect(x: join - 10, y: bottom - 10, width: 20, height: 20))
            context.fill(ring, with: .color(Color(nsColor: .windowBackgroundColor)))
            context.stroke(ring, with: .color(.accentColor), lineWidth: 3.5)

            context.draw(Text(verbatim: source).font(.callout.weight(.semibold)).foregroundStyle(.purple),
                         at: CGPoint(x: (fork + join) / 2, y: top - 20))
            context.draw(Text(verbatim: target).font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor),
                         at: CGPoint(x: (fork + join) / 2, y: bottom + 20))
        }
        .accessibilityLabel(Text("\(source) joins \(target)"))
    }
}
