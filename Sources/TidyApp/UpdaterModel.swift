import AppKit
import Combine
import TidyCore

@MainActor
final class UpdaterModel: ObservableObject {
    @Published private(set) var updates: [AvailableUpdate] = []
    @Published private(set) var packages: [HomebrewPackage] = []
    @Published private(set) var isChecking = false
    @Published private(set) var hasChecked = false
    @Published private(set) var upgrading: Set<String> = []
    @Published var errorMessage: String?
    @Published private(set) var homebrewError: String?

    let hasHomebrew = Homebrew.executable != nil

    func check() {
        guard !isChecking, upgrading.isEmpty else { return }
        errorMessage = nil
        isChecking = true
        Task {
            let apps = await Task.detached { () -> [InstalledApp] in
                AppInventory.apps(in: AppInventory.defaultFolders())
            }.value
            updates = await SparkleUpdateChecker().check(apps, osVersion: SparkleUpdateChecker.currentOSVersion)
            if hasHomebrew {
                do {
                    packages = try await Homebrew.outdatedPackages()
                    homebrewError = nil
                } catch {
                    homebrewError = "Couldn't check Homebrew updates: \(error.localizedDescription)"
                }
            }
            isChecking = false
            hasChecked = true
        }
    }

    var isUpdating: Bool { !upgrading.isEmpty }
    var updatablePackages: [HomebrewPackage] { packages.filter { !$0.isPinned } }

    func upgrade(_ package: HomebrewPackage) {
        upgradePackages([package])
    }

    func upgradeAll() {
        upgradePackages(updatablePackages)
    }

    private func upgradePackages(_ chosen: [HomebrewPackage]) {
        guard !isChecking, !isUpdating else { return }
        let eligible = chosen.filter { !$0.isPinned }
        guard !eligible.isEmpty else { return }
        errorMessage = nil
        upgrading = Set(eligible.map(\.id))
        Task {
            defer { upgrading = [] }
            var failures: [String] = []
            for kind in HomebrewPackage.Kind.allCases {
                let batch = eligible.filter { $0.kind == kind }
                guard !batch.isEmpty else { continue }
                do {
                    try await Homebrew.upgrade(batch)
                } catch {
                    failures.append("Couldn't update \(batch.map(\.token).joined(separator: ", ")): \(error.localizedDescription)")
                }
            }
            do {
                packages = try await Homebrew.outdatedPackages()
                homebrewError = nil
                let remaining = eligible.filter { requested in packages.contains { $0.id == requested.id } }
                if failures.isEmpty, !remaining.isEmpty {
                    failures.append("Homebrew still reports updates for \(remaining.map(\.token).joined(separator: ", ")).")
                }
            } catch {
                let message = "Couldn't refresh Homebrew updates: \(error.localizedDescription)"
                homebrewError = message
                failures.append(message)
            }
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
        }
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

}
