import AppKit
import SwiftUI
import TidyCore

struct UpdaterView: View {
    @ObservedObject var model: UpdaterModel
    @AppStorage("appUpdatesExpanded") private var appsExpanded = true
    @AppStorage("homebrewUpdatesExpanded") private var homebrewExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(summary)
                    .font(.headline)
                Spacer()
                if model.isChecking {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Check for Updates") { model.check() }
                    .disabled(model.isChecking || model.isUpdating)
            }
            .padding(12)
            Divider()
            if !model.hasChecked {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down.app")
                        .font(.system(size: 56))
                        .foregroundColor(.accentColor)
                    Text("Check apps that update themselves (Sparkle) and Homebrew packages for newer versions.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                    Text("Checking contacts each app's update server. Nothing is installed without you.")
                        .foregroundStyle(.secondary)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    DisclosureGroup(isExpanded: $appsExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            if model.updates.isEmpty {
                                Text("No newer versions were found in the secure update feeds Tidy could check.")
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(model.updates) { update in
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: update.app.url.path))
                                        .resizable()
                                        .frame(width: 28, height: 28)
                                    VStack(alignment: .leading) {
                                        Text(update.app.name)
                                        Text("\(update.currentVersion) → \(update.item.displayVersion)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if let notes = update.item.releaseNotesURL {
                                        Button("Release Notes") { model.open(notes) }
                                    }
                                    Button("Open App to Update") { model.open(update.app.url) }
                                        .help("Opens the app. Its own updater (usually Check for Updates… in the app menu) installs the new version.")
                                }
                            }
                        }
                        .padding(.top, 8)
                        .padding(.leading, 8)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Apps")
                                .font(.title3.bold())
                            Text(model.updates.count == 1 ? "1 update" : "\(model.updates.count) updates")
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .padding(.vertical, 6)
                    if model.hasHomebrew {
                        HomebrewUpdatesSection(packages: model.packages,
                                               upgrading: model.upgrading,
                                               isChecking: model.isChecking,
                                               error: model.homebrewError,
                                               isExpanded: $homebrewExpanded,
                                               update: { model.upgrade($0) },
                                               updateAll: { model.upgradeAll() })
                    }
                }
            }
        }
        .navigationTitle("Updater")
        // Back from updating an app in its own window, the list checks again by itself.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.hasChecked { model.check() }
        }
        .alert("Something went wrong", isPresented: errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var summary: String {
        guard model.hasChecked else { return "Updates" }
        if model.homebrewError != nil { return "Homebrew update check failed" }
        let count = model.updates.count + model.packages.count
        return count == 0 ? "No updates found" : count == 1 ? "1 update available" : "\(count) updates available"
    }

    private var errorShown: Binding<Bool> {
        Binding(get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } })
    }
}


struct HomebrewUpdatesSection: View {
    let packages: [HomebrewPackage]
    let upgrading: Set<String>
    let isChecking: Bool
    let error: String?
    @Binding var isExpanded: Bool
    let update: (HomebrewPackage) -> Void
    let updateAll: () -> Void

    private var isUpdating: Bool { !upgrading.isEmpty }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 18) {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    if !packages.isEmpty {
                        Text("Showing the last successful check.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if packages.isEmpty {
                    Text("All Homebrew packages are up to date.")
                        .foregroundStyle(.secondary)
                }
                packageGroup("Casks", description: "Applications & SDKs", kind: .cask)
                packageGroup("Formulae", description: "Tools & Libraries", kind: .formula)
            }
            .padding(.top, 8)
            .padding(.leading, 8)
        } label: {
            HStack(spacing: 8) {
                Text("Homebrew")
                    .font(.title3.bold())
                Text(packages.count == 1 ? "1 update" : "\(packages.count) updates")
                    .foregroundStyle(.secondary)
                Spacer()
                if isUpdating {
                    ProgressView().controlSize(.small)
                }
                Button("Update All", action: updateAll)
                    .buttonStyle(.bordered)
                    .disabled(isChecking || isUpdating || !packages.contains { !$0.isPinned })
                    .help("Update all unpinned Homebrew packages listed here.")
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func packageGroup(_ title: String, description: String, kind: HomebrewPackage.Kind) -> some View {
        let items = packages.filter { $0.kind == kind }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(.body.weight(.semibold))
                    Text("\(items.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .help(description)
                ForEach(items) { package in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(package.token)
                                .textSelection(.enabled)
                            Text("\(package.installedVersion) → \(package.currentVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if package.isPinned {
                            Label("Pinned", systemImage: "pin")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if upgrading.contains(package.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Update") { update(package) }
                                .buttonStyle(.bordered)
                                .disabled(isChecking || isUpdating)
                                .accessibilityLabel("Update \(package.token)")
                        }
                    }
                    .padding(.leading, 16)
                }
            }
        }
    }
}
