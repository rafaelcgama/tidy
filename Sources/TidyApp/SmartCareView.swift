import AppKit
import SwiftUI
import TidyCore

/// One scan across cleanup and protection, with a single report before anything changes.
struct SmartCareView: View {
    @ObservedObject var model: SmartCareModel
    @ObservedObject var reminders: ReminderModel
    @Binding var selection: Module?
    @ObservedObject var tidy = TidyUpdateModel.shared
    @ObservedObject private var mailJunk = MailJunkModel.shared
    @Environment(\.openWindow) private var openWindow
    @State private var reviewing: Review?
    @State private var confirmingEmptyTrash = false
    @State private var trashError: String?
    /// A quiet note in the Trash card, such as "already empty"; not worth an alert.
    @State private var trashNotice: String?

    /// What the confirmation lists before anything moves, and the report it came from.
    private struct Review {
        let items: [ScanItem]
        let report: SmartCareReport
        let temporaryPlans: [PackageMaintenancePlan]
    }

    var body: some View {
        content
            .navigationTitle("Smart Care")
            .sheet(isPresented: reviewShown) {
                if let review = reviewing {
                    ReviewSheet(title: "Clean this junk?",
                                actionTitle: review.temporaryPlans.isEmpty ? "Move to Quarantine" : "Clean",
                                items: review.items,
                                retentionDays: model.store.retentionDays,
                                compactReview: true,
                                includesPermanentCleanup: !review.temporaryPlans.isEmpty) {
                        reviewing = nil
                        model.clean(review.items, temporaryPlans: review.temporaryPlans, from: review.report)
                    } onCancel: {
                        reviewing = nil
                    }
                }
            }
            .alert("Something went wrong", isPresented: errorShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
            .confirmationDialog("Empty the Trash?", isPresented: $confirmingEmptyTrash, titleVisibility: .visible) {
                Button("Empty Trash", role: .destructive) {
                    trashNotice = nil
                    Task {
                        switch await Task.detached(operation: { FinderTrash().empty() }).value {
                        case .emptied:
                            break
                        case .alreadyEmpty:
                            trashNotice = "The Trash is already empty."
                        case .notAllowed:
                            trashError = "macOS didn't let Tidy control Finder. You can allow it under System Settings › Privacy & Security › Automation."
                        case .stillEmptying:
                            trashError = "Finder is still emptying the Trash. A big Trash can take a few minutes; open it later to check."
                        case .failed(let reason):
                            trashError = "Finder didn't empty the Trash. It said: \(reason)"
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes items in Finder's Trash and can't be undone.")
            }
            .alert("Couldn't Empty Trash", isPresented: Binding(
                get: { trashError != nil },
                set: { if !$0 { trashError = nil } }
            )) {
                Button("OK", role: .cancel) { trashError = nil }
                Button("Open Trash") { FinderTrash.show() }
            } message: {
                Text(trashError ?? "")
            }
    }

    private var reviewShown: Binding<Bool> {
        Binding(get: { reviewing != nil }, set: { if !$0 { reviewing = nil } })
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } })
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            VStack(spacing: 16) {
                Image(systemName: "sparkles")
                    .font(.system(size: 64))
                    .foregroundColor(.accentColor)
                Text("One scan for junk, login items and browser settings.")
                    .font(.title3)
                Text("You'll see everything it finds before anything changes.")
                    .foregroundStyle(.secondary)
                Button("Scan") { model.run() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                // A due reminder below already says how long it has been.
                if !reminders.due.contains(where: { $0.scan == .smartCare }) {
                    Text("Last scan: \(reminders.lastScanText(.smartCare))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Found by the check when Tidy starts; nothing installs until you choose to.
                if let release = tidy.available {
                    HStack {
                        Image(systemName: "arrow.down.circle")
                        Text("Tidy \(release.version) is available.")
                        Button("Update Tidy…") { openWindow(id: TidyUpdateWindow.id) }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
                }
                ForEach(reminders.due) { due in
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                        Text(due.text)
                        if due.scan == .malware {
                            Button("Open Protection") { selection = .protection }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .running(let step):
            VStack(spacing: 12) {
                ProgressView()
                Text(step)
                    .foregroundStyle(.secondary)
                Button("Stop") { model.cancel() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .report(let report):
            reportView(report)
        case .choosing(let report):
            listView(report)
        case .cleaning:
            ProgressView("Cleaning…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done(let result):
            VStack(spacing: 14) {
                let outcome = model.temporaryCleanupResult
                Image(systemName: outcome.failures.isEmpty ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.system(size: 56))
                    .foregroundColor(outcome.failures.isEmpty ? .green : .orange)
                Text(outcome.failures.isEmpty ? "Cleanup finished" : "Some unused data was left alone")
                    .font(.title2.bold())
                if !result.removed.isEmpty {
                    Text("Moved \(ByteFormat.string(result.freedBytes)) of junk to Quarantine. Space is freed when Quarantine is emptied after \(model.store.retentionDays) days.")
                        .foregroundStyle(.secondary)
                }
                if outcome.completedCount > 0 {
                    Text("Cleanup of unused temporary data and dependencies finished separately. That part cannot be undone.")
                        .foregroundStyle(.secondary)
                }
                if !outcome.failures.isEmpty {
                    Text("Scan again to retry anything that could not be cleared.")
                        .foregroundStyle(.secondary)
                    DisclosureGroup("Details") {
                        ScrollView { Text(outcome.failures.joined(separator: "\n\n")).textSelection(.enabled) }
                            .frame(maxHeight: 140)
                    }
                }
                if !result.skipped.isEmpty {
                    Text("\(result.skipped.count) items were skipped because they were in use, protected or already gone.")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    if let batch = result.batch {
                        Button(outcome.completedCount > 0 ? "Undo Quarantine Cleanup" : "Undo") { model.undo(batch) }
                    }
                    Button("Done") { model.reset() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var mailJunkText: some View {
        switch mailJunk.status {
        case .ready:
            Text("Marks the unread messages in Mail's Junk and Trash as read, in all your accounts.")
        case .marking:
            Text("Asking Mail to mark Junk and Trash as read…")
        case .finished:
            Text(mailJunk.feedback ?? "Mail finished.")
                .foregroundStyle(mailJunk.hasWarning ? Color.orange : Color.primary)
        }
    }

    /// "3 more leftovers of removed apps (12 MB) aren't selected…"
    private func unsureText(_ items: [ScanItem], more: Bool) -> String {
        let what = items.count == 1 ? "leftover of removed apps isn't" : "leftovers of removed apps aren't"
        return "\(items.count) \(more ? "more " : "")\(what) selected (\(ByteFormat.string(items.totalSize))), because Tidy can't be sure. Click Cleanup to review them."
    }

    private func reportView(_ report: SmartCareReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Cleanup", symbol: "trash.circle.fill", tint: .blue, action: { model.choose(report) }) {
                    let selected = model.selectedCleanup
                    // What removed apps left that Tidy can't be sure about isn't selected, so it's named here.
                    let unsure = model.cleanup.filter { !$0.isSelected && $0.category == LeftoverFinder.orphanCategory }
                    if !model.hasCleanup {
                        Text("No junk to clean.")
                            .foregroundStyle(.secondary)
                    } else if !model.hasSelectedCleanup && unsure.isEmpty {
                        Text("Nothing is selected for you. Click Cleanup to review files that may still be in use.")
                            .foregroundStyle(.secondary)
                    }
                    if !selected.isEmpty {
                        Text("\(ByteFormat.string(selected.totalSize)) of caches, logs, leftovers of removed apps and other junk in \(selected.count) items.")
                    }
                    if !unsure.isEmpty {
                        Text(unsureText(unsure, more: !selected.isEmpty))
                            .foregroundStyle(.secondary)
                    }
                    if !model.selectedTemporaryCleanup.isEmpty {
                        Text("Unused temporary data and dependencies can also be cleared. Its size is not available in advance.")
                            .foregroundStyle(.secondary)
                    }
                    if !model.cacheWarnings.isEmpty {
                        Text("Some temporary files could not be checked and were left alone.")
                            .foregroundStyle(.secondary)
                    }
                    if model.hasCleanup {
                        Button("Clean…") {
                            reviewing = Review(items: model.selectedCleanup, report: report, temporaryPlans: model.selectedTemporaryCleanup)
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.hasSelectedCleanup)
                    }
                }

                // macOS keeps what's in the Trash from apps without Full Disk Access, so Finder shows and empties it.
                Card(title: "Trash", symbol: "trash.fill", tint: .orange) {
                    Text(trashNotice ?? "Finder shows what's in the Trash and empties it.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open Trash") { FinderTrash.show() }
                        Button("Empty Trash…") { confirmingEmptyTrash = true }
                    }
                }

                // Mail marks the messages itself, in each account and on each account's server.
                Card(title: "Junk and Trash Mail", symbol: "xmark.bin.fill", tint: .brown) {
                    mailJunkText
                    HStack {
                        Button("Mark Junk and Trash as Read") { mailJunk.markRead() }
                            .disabled(mailJunk.status == .marking)
                        if mailJunk.status == .marking {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }

                Card(title: "Protection", symbol: "checkmark.shield.fill",
                     tint: report.findings.contains { $0.severity == .danger } ? .red : .green) {
                    if report.findings.isEmpty {
                        Text("Nothing suspicious in login items, agents or browser settings.")
                            .foregroundStyle(.secondary)
                    } else {
                        let serious = report.findings.filter { $0.severity == .danger }.count
                        Text("\(report.findings.count) things worth a look, \(serious) of them serious.")
                        Button("Open Protection") { selection = .protection }
                    }
                }

                HStack {
                    Spacer()
                    Button("Scan Again") { model.run() }
                }
            }
            .padding(20)
        }
    }

    /// Everything the scan found, by kind, to tick item by item before cleaning.
    private func listView(_ report: SmartCareReport) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.closeList(report) } label: {
                    Label("Report", systemImage: "chevron.left")
                }
                Spacer()
                Text(model.temporaryCleanup.isEmpty ? "\(model.cleanup.count) items, \(ByteFormat.string(model.cleanup.totalSize)) in all" : "\(ByteFormat.string(model.cleanup.totalSize)) + temporary data")
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            Divider()
            List {
                ForEach(model.cleanupGroups) { group in
                    ItemGroupRow(group: group,
                                 toggleItem: { model.toggle($0) },
                                 setCategory: { model.setCategory($0, selected: $1) })
                }
                if !model.temporaryCleanup.isEmpty {
                    Toggle(isOn: $model.includeTemporaryCleanup) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Unused files and dependencies")
                            Text("Cleared permanently; size is not available in advance.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            Divider()
            SelectionBar(allSelected: model.allCleanupSelected,
                         summary: model.selectionSummary,
                         selectAll: { model.selectAll($0) }) {
                Button("Clean…") { reviewing = Review(items: model.selectedCleanup, report: report, temporaryPlans: model.selectedTemporaryCleanup) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.hasSelectedCleanup)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            Text("Tidy selects disposable data it can identify confidently. System caches and logs are never selected for you, because removing them needs your administrator password. Warnings explain what may still be useful. Items listed with a path wait in Quarantine for \(model.store.retentionDays) days, so you can put them back. Right-click an item to reveal it in Finder.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            if model.cleanup.contains(where: { $0.category == "User caches" }) {
                Text("User caches are temporary data apps can rebuild. Recently changed caches stay unchecked because they may still be useful; expand a group to see the warning.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], 12)
            }
        }
    }
}

private struct Card<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    var action: (() -> Void)? = nil
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundColor(tint)
                .frame(width: 36)
                .allowsHitTesting(action == nil)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .allowsHitTesting(action == nil)
                content
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background {
            if let action {
                Button(action: action) {
                    RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Review \(title)")
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08))
            }
        }
    }
}

extension FinderTrash {
    /// Finder's Trash, as the Dock opens it. If macOS doesn't let Tidy ask Finder, your Trash folder,
    /// which holds only what you deleted on this Mac.
    @MainActor static func show() {
        Task {
            if await Task.detached(operation: { FinderTrash().open() }).value { return }
            NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
        }
    }
}
