import Foundation

public enum PackageMaintenanceAction: String, CaseIterable, Identifiable, Sendable {
    case homebrewCleanup, uvPrune, pnpmPrune, homebrewAutoremove

    public var id: String { rawValue }
    public var tool: PackageTool {
        switch self {
        case .homebrewCleanup, .homebrewAutoremove: return .homebrew
        case .uvPrune: return .uv
        case .pnpmPrune: return .pnpm
        }
    }
    public var title: String {
        switch self {
        case .homebrewCleanup: return "Homebrew Cleanup"
        case .uvPrune: return "Unused uv Cache"
        case .pnpmPrune: return "Unused pnpm Packages"
        case .homebrewAutoremove: return "Unused Homebrew Dependencies"
        }
    }
    public var hasPreview: Bool { tool == .homebrew }
    var previewArguments: [String] {
        switch self {
        case .homebrewCleanup: return ["cleanup", "--dry-run"]
        case .uvPrune: return ["cache", "dir"]
        case .pnpmPrune: return ["store", "path"]
        case .homebrewAutoremove: return ["autoremove", "--dry-run"]
        }
    }
    var runArguments: [String] {
        switch self {
        case .homebrewCleanup: return ["cleanup"]
        case .uvPrune: return ["cache", "prune"]
        case .pnpmPrune: return ["store", "prune"]
        case .homebrewAutoremove: return ["autoremove"]
        }
    }
}

public struct PackageMaintenancePlan: Identifiable, Sendable {
    public let id = UUID()
    public let action: PackageMaintenanceAction
    public let executable: URL
    public let preview: String
    public let reviewedAt: Date
    public var canRun: Bool { !action.hasPreview || !preview.isEmpty }
}

public struct PackageMaintenance: Sendable {
    let home: URL
    let resolve: @Sendable (PackageTool) -> URL?
    let runner: PackageCommandRunner
    let gate: PackageToolGate
    let now: @Sendable () -> Date

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                resolve: (@Sendable (PackageTool) -> URL?)? = nil,
                runner: PackageCommandRunner = .live, gate: PackageToolGate = .shared,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.home = home
        self.resolve = resolve ?? { $0.executable(home: home) }
        self.runner = runner
        self.gate = gate
        self.now = now
    }

    /// A scan only prepares fixed cache-cleanup commands. It never removes anything.
    public struct Preparation: Sendable {
        public var plans: [PackageMaintenancePlan] = []
        public var warnings: [String] = []

        /// A native Homebrew cleanup and a Quarantine move must never own the same cache.
        public func managedRoots(home: URL, caches: [PackageCacheScanner.Cache]) -> [URL] {
            guard plans.contains(where: { $0.action == .homebrewCleanup }) else { return [] }
            return caches.filter { $0.category == "Homebrew cache" }.map {
                home.appendingPathComponent($0.relativePath)
            } + [home.appendingPathComponent("Library/Caches/Homebrew")]
        }
    }

    public struct Completion: Sendable {
        public var completedCount = 0
        public var failures: [String] = []
        public init() {}
    }

    public func prepare() async throws -> Preparation {
        var result = Preparation()
        for action in PackageMaintenanceAction.allCases where isAvailable(action) {
            try Task.checkCancellation()
            do {
                let plan = try await review(action)
                if plan.canRun { result.plans.append(plan) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.warnings.append("\(action.tool.name): \(error.localizedDescription)")
            }
        }
        return result
    }

    /// Runs only the plans included in the user's single cleanup confirmation.
    /// A failed tool must not hide the result of the others or trigger an automatic retry.
    public func clean(_ plans: [PackageMaintenancePlan]) async -> Completion {
        var result = Completion()
        for plan in plans {
            if Task.isCancelled {
                result.failures.append("Remaining temporary files were left alone because cleanup was stopped.")
                break
            }
            do {
                _ = try await perform(plan)
                result.completedCount += 1
            } catch {
                result.failures.append("\(plan.action.tool.name): \(error.localizedDescription)")
            }
        }
        return result
    }

    public func isAvailable(_ action: PackageMaintenanceAction) -> Bool { resolve(action.tool) != nil }

    public func review(_ action: PackageMaintenanceAction) async throws -> PackageMaintenancePlan {
        try await gate.perform(action.tool) { try await makePlan(action) }
    }

    /// Only enum-defined commands can execute. Review again under the same lock immediately before
    /// deletion, so Tidy's updater cannot change Homebrew's state between this check and execution.
    public func perform(_ plan: PackageMaintenancePlan) async throws -> String {
        try await gate.perform(plan.action.tool) {
            guard now().timeIntervalSince(plan.reviewedAt) <= 300,
                  now().timeIntervalSince(plan.reviewedAt) >= 0 else {
                throw PackageToolError("This review has expired. Review the cleanup again before continuing.")
            }
            guard resolve(plan.action.tool)?.resolvingSymlinksInPath() == plan.executable.resolvingSymlinksInPath() else {
                throw PackageToolError("The package tool changed. Review again before continuing.")
            }
            guard plan.canRun else { throw PackageToolError("There is nothing to clean in this review.") }
            let fresh = try await makePlan(plan.action)
            guard fresh.preview == plan.preview else {
                throw PackageToolError("The cleanup changed since you reviewed it. Review again before continuing.")
            }
            let result = try await runner.run(PackageInvocation(tool: plan.action.tool, executable: plan.executable,
                                                                arguments: plan.action.runArguments, home: home, timeout: 600))
            do {
                _ = try result.checked(plan.action.tool)
            } catch {
                throw PackageToolError("\(error.localizedDescription)\nSome items may already have been removed. Review again before retrying.")
            }
            return result.combinedOutput.isEmpty ? "\(plan.action.title) finished." : result.combinedOutput
        }
    }

    private func makePlan(_ action: PackageMaintenanceAction) async throws -> PackageMaintenancePlan {
        guard let executable = resolve(action.tool) else {
            throw PackageToolError("\(action.tool.name) isn't installed or couldn't be found.")
        }
        let result = try await runner.run(PackageInvocation(tool: action.tool, executable: executable,
                                                            arguments: action.previewArguments, home: home, timeout: 30))
        _ = try result.checked(action.tool)
        let preview: String
        if action.hasPreview {
            preview = result.combinedOutput
        } else {
            guard let path = PackageCacheDiscovery.path(in: result.output) else {
                throw PackageToolError("Couldn't locate \(action.tool.name)'s cache. No cleanup was started.")
            }
            guard !AutomaticScanScope.isPrivate(path, home: home) else {
                throw PackageToolError("This store is in a personal folder or on another volume. It was left alone.")
            }
            let scope = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
            guard !AutomaticScanScope.isPrivate(scope.path, home: home), scope.path != "/", scope != home.standardizedFileURL.resolvingSymlinksInPath() else {
                throw PackageToolError("The tool returned an unsafe store location. No cleanup was started.")
            }
            preview = path
        }
        return PackageMaintenancePlan(action: action, executable: executable, preview: preview, reviewedAt: now())
    }
}
