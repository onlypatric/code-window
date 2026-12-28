import SwiftUI

/// One place that two branches changed differently.
struct ConflictItem: Identifiable, Equatable {
    enum Choice { case mine, theirs, both }

    let id: Int
    var mine: String
    var theirs: String
    var choice: Choice?
}

/// Choosing what to keep, one place at a time, without any markers in the code.
struct ConflictView: View {
    let file: String
    let mineName: String
    let theirsName: String
    @State var items: [ConflictItem]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file).font(.title3.weight(.semibold))
                    Text("Both branches changed the same lines. Click the version you want.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let decided = items.count { $0.choice != nil }
                ProgressView(value: Double(decided), total: Double(items.count)) {
                    Text("\(decided) of \(items.count) decided").font(.callout)
                }
                .frame(width: 150)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(spacing: 22) {
                    ForEach($items) { $item in
                        ConflictCard(item: $item, mineName: mineName, theirsName: theirsName)
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Button("Stop Merging") {}
                    .help("Everything goes back to how it was before the merge")
                Spacer()
                Button("Edit by Hand") {}
                Button("Finish Merge") {}
                    .buttonStyle(.borderedProminent)
                    .disabled(items.contains { $0.choice == nil })
            }
            .controlSize(.large)
            .padding(16)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct ConflictCard: View {
    @Binding var item: ConflictItem
    let mineName: String
    let theirsName: String

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VersionButton(name: mineName, code: item.mine, color: .accentColor,
                              isChosen: item.choice == .mine || item.choice == .both,
                              isRejected: item.choice == .theirs) { item.choice = .mine }
                VersionButton(name: theirsName, code: item.theirs, color: .purple,
                              isChosen: item.choice == .theirs || item.choice == .both,
                              isRejected: item.choice == .mine) { item.choice = .theirs }
            }
            Button("Keep Both") { item.choice = .both }
                .buttonStyle(.link)
        }
        .animation(.snappy(duration: 0.2), value: item.choice)
    }
}

private struct VersionButton: View {
    let name: String
    let code: String
    let color: Color
    let isChosen: Bool
    let isRejected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").imageScale(.small)
                    Text("On \(name)").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                        .imageScale(.large)
                }
                .foregroundStyle(color)
                .font(.callout)
                Text(verbatim: code)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(color.opacity(isChosen ? 0.13 : 0.05), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(color.opacity(isChosen ? 1 : 0.25), lineWidth: isChosen ? 2 : 1)
            }
            .opacity(isRejected ? 0.45 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
