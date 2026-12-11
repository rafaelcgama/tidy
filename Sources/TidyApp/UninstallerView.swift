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
    /// The list's share of the width. The divider moves both ways, and Tidy remembers where you left it.
    @AppStorage("uninstallerListShare") private var listShare = 0.62
    /// `listShare` when a drag of the divider began.
    @State private var dragStartShare: Double?

    private static let minListWidth: CGFloat = 240
    private static let minDetailWidth: CGFloat = 320

    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width
            HStack(spacing: 0) {
                appList
                    .frame(width: listWidth(share: listShare, total: total))
                    .dropDestination(for: URL.self, action: { urls, _ in model.open(dropped: urls) },
                                     isTargeted: { dropTargeted = $0 })
                splitter(total: total)
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) { noticeBanner }
                    .dropDestination(for: URL.self, action: { urls, _ in model.open(dropped: urls) },
                                     isTargeted: { dropTargeted = $0 })
            }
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

    /// The list's width for a share of the whole.
    private func listWidth(share: Double, total: CGFloat) -> CGFloat {
        clamped(total * share, total: total)
    }

    /// A list width that leaves both sides room.
    private func clamped(_ width: CGFloat, total: CGFloat) -> CGFloat {
        max(Self.minListWidth, min(width, total - Self.minDetailWidth))
    }

    /// The line between the list and the right side; drag it either way.
    private func splitter(total: CGFloat) -> some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                guard total > 0 else { return }
                                let start = dragStartShare ?? listShare
                                if dragStartShare == nil { dragStartShare = start }
                                let width = clamped(listWidth(share: start, total: total) + drag.translation.width, total: total)
                                listShare = Double(width / total)
                            }
                            .onEnded { _ in dragStartShare = nil }
                    )
            }
            .zIndex(1)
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

    private var searchPrompt: String {
        switch model.kind {
        case .applications: return "Search apps"
        case .widgets: return "Search widgets"
        case .plugins: return "Search plug-ins"
        }
    }

    private var appList: some View {
        VStack(spacing: 0) {
            // As in AppCleaner: pick what the list shows.
            HStack(spacing: 6) {
                Picker("Show", selection: $model.kind) {
                    ForEach(UninstallerModel.Kind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button { model.loadApps() } label: {
                    if model.isLoadingApps {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .help("Refresh the list")
                .disabled(model.isLoadingApps)
            }
            .padding([.horizontal, .top], 8)
            TextField(searchPrompt, text: $model.search)
                .textFieldStyle(.roundedBorder)
                .padding([.horizontal, .top], 8)
            if model.kind == .applications {
                Picker("Sort by", selection: $model.sort) {
                    ForEach(UninstallerModel.Sort.allCases) { sort in
                        Text(sort.rawValue).tag(sort)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding([.horizontal, .top], 8)
            }
            List(selection: $model.selection) {
                if let dropped = model.dropped {
                    Section("Dragged in") {
                        row(dropped)
                    }
                }
                switch model.kind {
                case .applications:
                    let user = model.userApps
                    if !user.isEmpty {
                        Section("User Applications") {
                            ForEach(user) { row($0) }
                        }
                    }
                    Section("System Applications") {
                        ForEach(model.systemApps) { row($0) }
                    }
                case .widgets:
                    Section("Widgets") {
                        let widgets = model.filteredWidgets
                        if widgets.isEmpty {
                            emptyRow(model.search.isEmpty
                                     ? "No widgets. Today's widgets come inside their apps, and Tidy removes them with the app."
                                     : "No widget matches \u{201C}\(model.search)\u{201D}.")
                        }
                        ForEach(widgets) { row($0) }
                    }
                case .plugins:
                    let groups = model.filteredPlugins
                    if groups.isEmpty {
                        Section("Plugins") {
                            emptyRow(model.search.isEmpty ? "No plug-ins."
                                                          : "No plug-in matches \u{201C}\(model.search)\u{201D}.")
                        }
                    }
                    ForEach(groups) { group in
                        Section(group.kind.title) {
                            ForEach(group.items) { row($0) }
                        }
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    /// An app shows its version and when it was last opened; a plug-in or widget where it is, as in AppCleaner.
    private func row(_ item: InstalledApp) -> some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading) {
                Text(item.name)
                if item.isApp {
                    // Unused apps stand out: never opened, or not in six months.
                    Text([item.version, model.usageText(item)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundColor(model.isUnused(item) ? .orange : .secondary)
                } else {
                    Text((item.url.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .tag(item)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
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
            .multilineTextAlignment(.center)
            .padding(24)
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
                Text(model.selection?.isApp == false ? "Tidy removes it and everything its installer put on your Mac."
                                                     : "Tidy removes the app and everything it put on your Mac.")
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
                    Text(details(app))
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

    /// Id, version and, for an app, when it was last opened; a plug-in's id may be missing.
    private func details(_ item: InstalledApp) -> String {
        let usage = item.isApp ? model.usageText(item) : nil
        return [item.bundleID.isEmpty ? nil : item.bundleID, item.version, usage].compactMap { $0 }.joined(separator: " · ")
    }
}
