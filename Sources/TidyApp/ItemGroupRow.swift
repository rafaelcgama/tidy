import AppKit
import SwiftUI
import TidyCore

/// A collapsible category with a checkbox for the whole group and one per item.
struct ItemGroupRow: View {
    let group: CategorySummary
    let toggleItem: (ScanItem) -> Void
    let setCategory: (String, Bool) -> Void
    @State private var expanded = false

    private var selectionText: String {
        if group.isFullySelected { return "\(ByteFormat.string(group.totalSize)) selected" }
        if !group.items.contains(where: \.isSelected) { return "\(ByteFormat.string(group.totalSize)) · Not selected" }
        return "\(ByteFormat.string(group.selectedSize)) of \(ByteFormat.string(group.totalSize)) selected"
    }

    private var cautionHelp: String {
        let reasons = Array(Set(group.items.compactMap(\.caution))).sorted()
        return (reasons + ["Expand this group to review individual items."]).joined(separator: "\n")
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.items) { item in
                HStack {
                    Toggle("", isOn: Binding(get: { item.isSelected }, set: { _ in toggleItem(item) }))
                        .labelsHidden()
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.label ?? item.url.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        // Where it is, so items with the same name (every project's node_modules) can be told apart.
                        Text(DisplayPath.folder(of: item.url))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let caution = item.caution {
                            Text(caution)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .help(item.url.path)
                    Spacer()
                    Text(ByteFormat.string(item.size))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .contextMenu {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                }
            }
        } label: {
            HStack {
                Toggle("", isOn: Binding(get: { group.isFullySelected },
                                         set: { setCategory(group.category, $0) }))
                    .labelsHidden()
                Text(group.category)
                    .fontWeight(.medium)
                if group.items.contains(where: { $0.caution != nil }) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .help(cautionHelp)
                        .accessibilityLabel(cautionHelp)
                }
                Spacer()
                Text(selectionText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .help(group.items.contains(where: { $0.caution != nil }) ? cautionHelp : group.category)
        }
    }
}
