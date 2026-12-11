import SwiftUI
import TidyCore

/// Shows exactly what will be moved, with sizes, before anything changes.
struct ReviewSheet: View {
    let title: String
    let actionTitle: String
    let items: [ScanItem]
    let retentionDays: Int
    var compactReview = false
    var includesPermanentCleanup = false
    /// Anything else this removal does that Quarantine can't undo, said plainly.
    var permanentNote: String? = nil
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @ObservedObject private var helper = AdminHelper.shared

    var body: some View {
        let adminCount = items.filter { AdminAccess.needsAdmin($0.url) }.count
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.bold())
            if !items.isEmpty {
                Text("\(items.count) items, \(ByteFormat.string(items.totalSize)). They go to quarantine for \(retentionDays) days, so you can undo this.")
                    .foregroundStyle(.secondary)
            }
            if includesPermanentCleanup {
                Label("Also permanently removes temporary data and dependencies that installed tools report as unused. This part cannot be undone, and its size is not available in advance. Apps may need to download or rebuild it later.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            if let permanentNote {
                Label(permanentNote, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if adminCount > 0 {
                Label(helper.isEnabled
                      ? "\(adminCount) of them need administrator rights, so Tidy's admin helper moves those."
                      : "\(adminCount) of them need administrator rights, so macOS asks for your password to move those.",
                      systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !compactReview {
                cleanupDetails
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: compactReview ? 200 : 420)
    }
    @ViewBuilder
    private var cleanupDetails: some View {
        if !items.isEmpty {
            Table(items) {
                TableColumn("Path") { item in
                    HStack(spacing: 4) {
                        if AdminAccess.needsAdmin(item.url) {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                                .help("Needs administrator rights")
                        }
                        // The label says which device a simulator is; the path is what moves.
                        Text(item.label.map { "\($0): \(item.url.path)" } ?? item.url.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.url.path)
                    }
                }
                TableColumn("Category") { item in
                    Text(item.category)
                }
                .width(min: 120, ideal: 150)
                TableColumn("Size") { item in
                    Text(ByteFormat.string(item.size))
                        .monospacedDigit()
                }
                .width(min: 70, ideal: 80)
            }
            .frame(minHeight: 260)
        }
    }

}
