import AppKit
import UniformTypeIdentifiers
import SwiftUI
import TidyCore

struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel
    /// What the confirmation lists before anything moves.
    @State private var reviewing: [ScanItem]?
    /// Whether an app is being dragged over the screen.
    @State private var dropTargeted = false

    var body: some View {
        HSplitView {
            appList
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
                .dropDestination(for: URL.self, action: { urls, _ in model.open(dropped: urls) },
                                 isTargeted: { dropTargeted = $0 })
            detail
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { noticeBanner }
                .dropDestination(for: URL.self, action: { urls, _ in model.open(dropped: urls) },
                                 isTargeted: { dropTargeted = $0 })
        }
        // Drag an app here from Finder, as with AppCleaner.
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("Uninstaller")
        // Read Applications again each time, so apps installed or removed while Tidy is open show up.
        .onAppear { model.loadApps() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.loadApps()
        }
        .sheet(isPresented: reviewShown) {
            if let items = reviewing {
                ReviewSheet(title: "Remove \(model.selection?.name ?? "this app")?",
                            actionTitle: "Move to Quarantine",
                            items: items,
                            retentionDays: model.store.retentionDays,
                            compactReview: true,
                            permanentNote: model.homebrewCask.map(homebrewNote)) {
                    reviewing = nil
                    model.remove(items)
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
    }

    /// Why an app dragged in was refused, on the screen rather than in an alert.
    @ViewBuilder
    private var noticeBanner: some View {
        if let text = model.notice {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("OK") { model.notice = nil }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            .padding(12)
        }
    }

    private func homebrewNote(_ cask: String) -> String {
        "Homebrew installed this app, so Tidy then runs \"\(HomebrewCasks.terminalCommand(cask))\" to keep Homebrew in step. "
            + "That step can't be undone: Homebrew forgets the app and may delete files of its own. "
            + "If you put the app back from Quarantine, Homebrew won't update it anymore."
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } })
    }

    private var reviewShown: Binding<Bool> {
        Binding(get: { reviewing != nil }, set: { if !$0 { reviewing = nil } })
    }

    private var appList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextField("Search apps", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                Button { model.loadApps() } label: {
                    if model.isLoadingApps {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help("Refresh the app list")
                .disabled(model.isLoadingApps)
            }
            .padding([.horizontal, .top], 8)
            Picker("Sort by", selection: $model.sort) {
                ForEach(UninstallerModel.Sort.allCases) { sort in
                    Text(sort.rawValue).tag(sort)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            List(selection: $model.selection) {
                if let dropped = model.dropped {
                    Section("Dragged in") {
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: dropped.url.path))
                                .resizable()
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading) {
                                Text(dropped.name)
                                Text(dropped.version ?? dropped.bundleID)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tag(dropped)
                    }
                }
                Section("Applications") {
                    ForEach(model.filteredApps) { app in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                .resizable()
                                .frame(width: 20, height: 20)
                            VStack(alignment: .leading) {
                                Text(app.name)
                                // Unused apps stand out: never opened, or not in six months.
                                Text([app.version, model.usageText(app)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundColor(model.isUnused(app) ? .orange : .secondary)
                            }
                        }
                        .tag(app)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.phase {
        case .empty:
            VStack(spacing: 10) {
                Image(systemName: "xmark.app")
                    .font(.system(size: 56))
                    .foregroundColor(.accentColor)
                Text("Drag an app here, or pick one in the list, to remove it and everything it put on your Mac.")
                Text("Sort by Last Opened to find apps you no longer use.")
                Text("Smart Care finds what apps you deleted long ago left behind.")
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .scanning:
            ProgressView("Looking for related files…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .results:
            results
        case .removing:
            ProgressView("Moving to quarantine…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done(let result, let homebrew):
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 56))
                    .foregroundColor(.green)
                Text(result.removed.isEmpty && homebrew != nil ? "Cleaned up"
                     : "Moved \(result.removed.count) items (\(ByteFormat.string(result.freedBytes))) to quarantine")
                    .font(.title2.bold())
                if let homebrew {
                    Text(homebrew)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                if !result.skipped.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(result.skipped.count) items weren't moved:")
                            .font(.headline)
                        List(Array(result.skipped.enumerated()), id: \.offset) { _, skipped in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skipped.item.url.path)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(skipped.item.url.path)
                                Text(skipped.reason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: 560, minHeight: 80, maxHeight: 200)
                    }
                }
                HStack {
                    if let batch = result.batch {
                        Button("Undo") { model.undo(batch) }
                    }
                    Button("Done") { model.finish() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Removing an app is a complete uninstall, so there's no list of files to go through: the app, its
    /// size and one button.
    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(16)
            if model.isRunning {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text("This app is running. Quit it before removing it.")
                    Spacer()
                    Button("Quit App") { model.quitSelectedApp() }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            Divider()
            VStack(spacing: 8) {
                Text("Tidy removes the app and everything it put on your Mac.")
                Text("It all goes to Quarantine for \(model.store.retentionDays) days, so you can undo it.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { model.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Remove…") { reviewing = model.selectedItems }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.selectedItems.isEmpty || model.isRunning)
            }
            .padding(12)
        }
    }

    @ViewBuilder
    private var header: some View {
        if let app = model.selection {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name)
                        .font(.title2.bold())
                    Text([app.bundleID, app.version, model.usageText(app)].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                    if let cask = model.homebrewCask {
                        Text("Installed with Homebrew (\(cask)). Tidy lets Homebrew know when it's removed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(ByteFormat.string(model.selectedItems.totalSize))
                    .font(.title3)
                    .monospacedDigit()
            }
        }
    }
}
