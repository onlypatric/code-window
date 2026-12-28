import SwiftUI

/// The top of the Git tab: where things stand in plain words, and one button
/// for the thing worth doing next.
struct SituationBar: View {
    let branch: String
    let situation: GitSituation
    /// What Undo would take back, if anything.
    let undoTitle: LocalizedStringResource?
    var onAction: () -> Void = {}

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(0.14), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(situation.title)
                    .font(.headline)
                Text(situation.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)

            if let undoTitle {
                Button {} label: {
                    Label { Text(undoTitle) } icon: { Image(systemName: "arrow.uturn.backward") }
                }
                .help("Everything goes back to how it was before")
            }
            Menu {
                Text(verbatim: branch)
            } label: {
                Label(branch, systemImage: "arrow.triangle.branch")
            }
            .fixedSize()
            if let action = situation.action {
                Button(action: onAction) {
                    Label { Text(action) } icon: { Image(systemName: situation.actionSymbol) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var symbol: String {
        switch situation.mood {
        case .calm: "checkmark"
        case .ready: "arrow.up.arrow.down"
        case .attention: "exclamationmark"
        }
    }

    private var color: Color {
        switch situation.mood {
        case .calm: .green
        case .ready: .accentColor
        case .attention: .orange
        }
    }
}
