import SwiftUI

/// The look shared by the Git screens.
enum GitStyle {
    static let rowHeight: CGFloat = 46
    static let laneWidth: CGFloat = 20

    /// One color per line of the graph. The branch you're on is always the
    /// accent color.
    static func color(_ index: Int) -> Color {
        index == 0 ? .accentColor : others[(index - 1) % others.count]
    }

    static var otherCount: Int { others.count }
    private static let others: [Color] = [.purple, .orange, .teal, .pink, .green, .indigo, .brown]

    static let added = Color.green
    static let removed = Color.red
}

/// A person's initials, instead of a picture that would have to be fetched.
struct PersonBadge: View {
    let name: String

    var body: some View {
        let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        Text(verbatim: name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined())
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Color(hue: hue, saturation: 0.45, brightness: 0.65), in: .circle)
            .help(Text(verbatim: name))
            .accessibilityHidden(true)
    }
}

/// How much a change adds and removes.
struct ChangeCount: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 5) {
            if added > 0 { Text(verbatim: "+\(added)").foregroundStyle(GitStyle.added) }
            if removed > 0 { Text(verbatim: "−\(removed)").foregroundStyle(GitStyle.removed) }
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement()
        .accessibilityLabel(Text("\(added) lines added, \(removed) removed"))
    }
}
