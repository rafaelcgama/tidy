import Combine
import Foundation
import TidyCore

@MainActor
final class SmartCareModel: ObservableObject {
    enum Phase {
        case idle
        case running(step: String)
        case report(SmartCareReport)
        /// The report's junk, listed by kind to tick item by item.
        case choosing(SmartCareReport)
        case cleaning
        case done(CleanResult)
    }

    @Published private(set) var phase: Phase = .idle
    /// The junk the last scan found, with your ticks. What's safe to remove starts ticked.
    @Published private(set) var cleanup: [ScanItem] = []
    @Published var errorMessage: String?
    @Published private(set) var cacheWarnings: [String] = []

    @Published private(set) var temporaryCleanup: [PackageMaintenancePlan] = []
    @Published var includeTemporaryCleanup = true
    @Published private(set) var temporaryCleanupResult = PackageMaintenance.Completion()
    private let maintenance = PackageMaintenance()

    let store: QuarantineStore
    private var task: Task<Void, Never>?

    init(store: QuarantineStore = QuarantineStore(root: QuarantineStore.defaultRoot)) {
        self.store = store
    }

    var cleanupGroups: [CategorySummary] { cleanup.groupedByCategory() }
    var selectedCleanup: [ScanItem] { cleanup.filter(\.isSelected) }
    var hasCleanup: Bool { !cleanup.isEmpty || !temporaryCleanup.isEmpty }
    var hasSelectedCleanup: Bool { !selectedCleanup.isEmpty || !selectedTemporaryCleanup.isEmpty }
    var selectedTemporaryCleanup: [PackageMaintenancePlan] { includeTemporaryCleanup ? temporaryCleanup : [] }
    var allCleanupSelected: Bool {
        hasCleanup && cleanup.allSatisfy(\.isSelected) && (temporaryCleanup.isEmpty || includeTemporaryCleanup)
    }
    var selectionSummary: String {
        let ordinary = selectedCleanup.selectionSummary(verb: "clean")
        guard !selectedTemporaryCleanup.isEmpty else { return ordinary }
        return selectedCleanup.isEmpty ? "Unused temporary data and dependencies selected" : "\(ordinary) + unused temporary data and dependencies"
    }

    func run() {
        task?.cancel()
        phase = .running(step: "Checking temporary files…")
        cacheWarnings = []
        temporaryCleanup = []
        includeTemporaryCleanup = true
        temporaryCleanupResult = PackageMaintenance.Completion()
        task = Task {
            do {
                let discovered = await PackageCacheDiscovery().discover()
                try Task.checkCancellation()
                let prepared = try await maintenance.prepare()
                try Task.checkCancellation()
                cacheWarnings = discovered.warnings + prepared.warnings
                // Keep caches owned by native cleanup out of Quarantine, including parent buckets.
                let homebrewRoots = prepared.managedRoots(home: FileManager.default.homeDirectoryForCurrentUser,
                                                         caches: discovered.caches)
                let report = try await SmartCare.standard(packageCaches: discovered.caches,
                                                         managedPackageRoots: discovered.managedRoots + homebrewRoots).run { step in
                    Task { @MainActor in
                        if case .running = self.phase {
                            self.phase = .running(step: step)
                        }
                    }
                }
                temporaryCleanup = prepared.plans
                cleanup = report.cleanup
                phase = .report(report)
                ReminderModel.shared.recordScan(.smartCare)
            } catch is CancellationError {
                phase = .idle
            } catch {
                errorMessage = error.localizedDescription
                phase = .idle
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    /// Lists the junk by kind, to tick item by item.
    func choose(_ report: SmartCareReport) {
        phase = .choosing(report)
    }

    /// Back to the report, keeping the ticks.
    func closeList(_ report: SmartCareReport) {
        phase = .report(report)
    }

    func toggle(_ item: ScanItem) {
        guard let index = cleanup.firstIndex(where: { $0.id == item.id }) else { return }
        cleanup[index].isSelected.toggle()
    }

    func setCategory(_ category: String, selected: Bool) {
        for index in cleanup.indices where cleanup[index].category == category {
            cleanup[index].isSelected = selected
        }
    }

    func selectAll(_ selected: Bool) {
        includeTemporaryCleanup = selected
        for index in cleanup.indices {
            cleanup[index].isSelected = selected
        }
    }

    /// Runs the confirmed selection: Quarantine first, followed by the separate temporary-data plans.
    func clean(_ items: [ScanItem], temporaryPlans: [PackageMaintenancePlan], from report: SmartCareReport) {
        phase = .cleaning
        task = Task {
            do {
                let result = try await AdminAwareCleaner.forApp(store: store, safePaths: report.safePaths).clean(items, dryRun: false)
                temporaryCleanupResult = await maintenance.clean(temporaryPlans)
                phase = .done(result)
            } catch {
                errorMessage = error.localizedDescription
                phase = .choosing(report)
            }
        }
    }

    func undo(_ batch: QuarantineBatch) {
        let cleaner = AdminAwareCleaner.forApp(store: store, safePaths: SafePaths(allowedRoots: []))
        task = Task {
            do {
                _ = try await cleaner.undo(batchID: batch.id)
            } catch {
                errorMessage = error.localizedDescription
            }
            reset()
        }
    }

    func reset() {
        cleanup = []
        temporaryCleanup = []
        includeTemporaryCleanup = true
        temporaryCleanupResult = PackageMaintenance.Completion()
        cacheWarnings = []
        phase = .idle
    }

}
