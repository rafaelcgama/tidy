import XCTest
@testable import TidyCore

private actor MaintenanceScript {
    private var results: [Subprocess.Result]
    private var calls: [[String]] = []

    init(_ results: [Subprocess.Result]) { self.results = results }

    func run(_ invocation: PackageInvocation) throws -> Subprocess.Result {
        calls.append(invocation.arguments)
        guard !results.isEmpty else { throw PackageToolError("Unexpected command in test") }
        return results.removeFirst()
    }

    func arguments() -> [[String]] { calls }
}

private actor MaintenanceLatch {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}

final class PackageMaintenanceTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/test")
    private let executable = URL(fileURLWithPath: "/test/package-tool")

    private func result(_ output: String = "", status: Int32 = 0, errors: String = "") -> Subprocess.Result {
        Subprocess.Result(status: status, output: output, errors: errors)
    }

    private func service(_ script: MaintenanceScript) -> PackageMaintenance {
        let executable = executable
        return PackageMaintenance(home: home, resolve: { _ in executable },
                                  runner: PackageCommandRunner { try await script.run($0) },
                                  gate: PackageToolGate())
    }

    func testHomebrewOnlyDeletesAfterAReviewAndAnUnchangedSecondPreview() async throws {
        for action in [PackageMaintenanceAction.homebrewCleanup, .homebrewAutoremove] {
            let preview = "Would remove: old-package (10 MB)\n"
            let script = MaintenanceScript([result(preview), result(preview), result("Removed old items")])
            let maintenance = service(script)
            let plan = try await maintenance.review(action)
            let before = await script.arguments()
            XCTAssertEqual(before, [action.previewArguments], "Opening a review must never execute cleanup")
            XCTAssertTrue(plan.canRun)
            let output = try await maintenance.perform(plan)
            XCTAssertEqual(output, "Removed old items")
            let after = await script.arguments()
            XCTAssertEqual(after, [action.previewArguments, action.previewArguments, action.runArguments])
            XCTAssertFalse(after.flatMap { $0 }.contains("--force"))
            XCTAssertFalse(after.flatMap { $0 }.contains("--prune=all"))
        }
    }

    func testChangedPreviewNeverRunsTheDestructiveCommand() async throws {
        let script = MaintenanceScript([result("Would remove: A"), result("Would remove: A and B")])
        let maintenance = service(script)
        let plan = try await maintenance.review(.homebrewCleanup)
        do {
            _ = try await maintenance.perform(plan)
            XCTFail("A changed review must be rejected")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("changed since you reviewed"))
        }
        let calls = await script.arguments()
        XCTAssertEqual(calls, [["cleanup", "--dry-run"], ["cleanup", "--dry-run"]])
    }

    func testExpiredAndChangedExecutableReviewsNeverRunAnyCommand() async throws {
        let script = MaintenanceScript([])
        let maintenance = service(script)
        for plan in [
            PackageMaintenancePlan(action: .homebrewCleanup, executable: executable, preview: "old", reviewedAt: Date().addingTimeInterval(-600)),
            PackageMaintenancePlan(action: .homebrewCleanup, executable: URL(fileURLWithPath: "/different/brew"), preview: "old", reviewedAt: Date())
        ] {
            do {
                _ = try await maintenance.perform(plan)
                XCTFail("An invalid review must be rejected")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Review") || error.localizedDescription.contains("review"))
            }
        }
        let calls = await script.arguments()
        XCTAssertTrue(calls.isEmpty)
    }

    func testEmptyOrFailedHomebrewPreviewCannotStartCleanup() async throws {
        let script = MaintenanceScript([result()])
        let maintenance = service(script)
        let plan = try await maintenance.review(.homebrewCleanup)
        XCTAssertFalse(plan.canRun)
        do {
            _ = try await maintenance.perform(plan)
            XCTFail("There is nothing to clean")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("nothing to clean"))
        }
        let calls = await script.arguments()
        XCTAssertEqual(calls, [["cleanup", "--dry-run"]])

        let failed = MaintenanceScript([result(status: 2, errors: "Permission denied")])
        do {
            _ = try await service(failed).review(.homebrewCleanup)
            XCTFail("A failed preview must be surfaced")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Permission denied"))
        }
    }

    func testNativePruningLocatesAndRechecksTheStoreWithoutRawDeletion() async throws {
        for action in [PackageMaintenanceAction.uvPrune, .pnpmPrune] {
            let path = "/Users/test/.cache/\(action.tool.rawValue)"
            let script = MaintenanceScript([result(path + "\n"), result(path + "\n"), result("Pruned unused entries")])
            let maintenance = service(script)
            let plan = try await maintenance.review(action)
            XCTAssertEqual(plan.preview, path)
            XCTAssertFalse(plan.action.hasPreview, "Native pruning must not pretend to provide an itemized preview")
            _ = try await maintenance.perform(plan)
            let calls = await script.arguments()
            XCTAssertEqual(calls, [action.previewArguments, action.previewArguments, action.runArguments])
        }
    }

    func testChangedNativeStoreAndMissingToolAreRejected() async throws {
        let script = MaintenanceScript([result("/Users/test/cache-a"), result("/Users/test/cache-b")])
        let maintenance = service(script)
        let plan = try await maintenance.review(.pnpmPrune)
        do {
            _ = try await maintenance.perform(plan)
            XCTFail("A different store was not reviewed")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("changed since you reviewed"))
        }
        let calls = await script.arguments()
        XCTAssertEqual(calls, [["store", "path"], ["store", "path"]])
        let missing = PackageMaintenance(resolve: { _ in nil })
        do {
            _ = try await missing.review(.uvPrune)
            XCTFail("Missing tools should not run")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("couldn't be found"))
        }
    }

    func testFailureRetainsOutputAndWarnsAboutPartialCleanup() async throws {
        let script = MaintenanceScript([result("Would remove: A"), result("Would remove: A"),
                                        result("Removed A", status: 1, errors: "Couldn't remove B")])
        let maintenance = service(script)
        let plan = try await maintenance.review(.homebrewCleanup)
        do {
            _ = try await maintenance.perform(plan)
            XCTFail("Cleanup did not finish")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Removed A"))
            XCTAssertTrue(error.localizedDescription.contains("Couldn't remove B"))
            XCTAssertTrue(error.localizedDescription.contains("Some items may already have been removed"))
        }
    }

    func testOneToolCannotRunConcurrentMaintenanceAndUpdates() async throws {
        let gate = PackageToolGate()
        let started = MaintenanceLatch()
        let finish = MaintenanceLatch()
        let running = Task {
            try await gate.perform(.homebrew) {
                await started.open()
                await finish.wait()
                return 1
            }
        }
        await started.wait()
        do {
            _ = try await gate.perform(.homebrew) { 2 }
            XCTFail("The same tool was already running")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("already busy"))
        }
        let otherTool = try await gate.perform(.uv) { 3 }
        XCTAssertEqual(otherTool, 3)
        await finish.open()
        let first = try await running.value
        XCTAssertEqual(first, 1)
        let next = try await gate.perform(.homebrew) { 4 }
        XCTAssertEqual(next, 4)
    }

    func testGateIsReleasedAfterAnOperationFails() async throws {
        let gate = PackageToolGate()
        do {
            _ = try await gate.perform(.homebrew) { throw PackageToolError("failed") }
            XCTFail("Expected failure")
        } catch {}
        let next = try await gate.perform(.homebrew) { 1 }
        XCTAssertEqual(next, 1)
    }

    func testRunnerHandlesLargeOutputOnBothStreams() async throws {
        let invocation = PackageInvocation(tool: .uv, executable: URL(fileURLWithPath: "/bin/sh"),
                                           arguments: ["-c", "/usr/bin/head -c 131072 /dev/zero; /usr/bin/head -c 131072 /dev/zero >&2"],
                                           home: FileManager.default.temporaryDirectory, timeout: 10)
        let response = try await PackageCommandRunner.live.run(invocation)
        XCTAssertEqual(response.status, 0)
        XCTAssertEqual(response.output.utf8.count, 131072)
        XCTAssertEqual(response.errors.utf8.count, 131072)
    }

    func testRunnerTimesOutInsteadOfHangingTheReview() async throws {
        let invocation = PackageInvocation(tool: .uv, executable: URL(fileURLWithPath: "/bin/sleep"),
                                           arguments: ["10"], home: FileManager.default.temporaryDirectory, timeout: 0.05)
        let start = Date()
        do {
            _ = try await PackageCommandRunner.live.run(invocation)
            XCTFail("The command should time out")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("took too long"))
            XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        }
    }
    func testCombinedScanOnlyPreparesCandidatesAndNeverRemovesAnything() async throws {
        let script = MaintenanceScript([result("Would remove: old-download"),
                                        result("/Users/test/.cache/uv"), result("/Users/test/Library/pnpm/store"),
                                        result("Would autoremove: unused dependency")])
        let prepared = try await service(script).prepare()
        XCTAssertEqual(prepared.plans.map(\.action), [.homebrewCleanup, .uvPrune, .pnpmPrune, .homebrewAutoremove])
        XCTAssertTrue(prepared.warnings.isEmpty)
        let calls = await script.arguments()
        XCTAssertEqual(calls, [["cleanup", "--dry-run"], ["cache", "dir"], ["store", "path"], ["autoremove", "--dry-run"]])
        XCTAssertFalse(calls.contains(["autoremove"]))
        XCTAssertFalse(calls.flatMap { $0 }.contains("uninstall"))
    }

    func testMissingToolsAndEmptyPreviewsDoNotProduceCleanupChoices() async throws {
        let script = MaintenanceScript([result(), result()])
        let executable = executable
        let maintenance = PackageMaintenance(home: home, resolve: { $0 == .homebrew ? executable : nil },
            runner: PackageCommandRunner { try await script.run($0) }, gate: PackageToolGate())
        let prepared = try await maintenance.prepare()
        XCTAssertTrue(prepared.plans.isEmpty)
        XCTAssertTrue(prepared.warnings.isEmpty)
        let calls = await script.arguments()
        XCTAssertEqual(calls, [["cleanup", "--dry-run"], ["autoremove", "--dry-run"]])
    }

    func testCombinedCleanupPreservesPartialResultsAndContinuesAfterOneToolFails() async throws {
        let preview = "Would remove: old-download"
        let uv = "/Users/test/.cache/uv"
        let pnpm = "/Users/test/Library/pnpm/store"
        let script = MaintenanceScript([result(preview), result(uv), result(pnpm), result("Would autoremove: dependency"),
                                        result(preview), result("Cleared old downloads"),
                                        result(uv), result("Partial uv cleanup", status: 1, errors: "busy"),
                                        result(pnpm), result("Pruned unused packages"),
                                        result("Would autoremove: dependency"), result("Removed unused dependency")])
        let maintenance = service(script)
        let prepared = try await maintenance.prepare()
        let completion = await maintenance.clean(prepared.plans)
        XCTAssertEqual(completion.completedCount, 3)
        XCTAssertEqual(completion.failures.count, 1)
        XCTAssertTrue(completion.failures[0].contains("Partial uv cleanup"))
        XCTAssertTrue(completion.failures[0].contains("Some items may already have been removed"))
        let calls = await script.arguments()
        XCTAssertEqual(calls.suffix(8), [["cleanup", "--dry-run"], ["cleanup"], ["cache", "dir"],
                                        ["cache", "prune"], ["store", "path"], ["store", "prune"],
                                        ["autoremove", "--dry-run"], ["autoremove"]])
    }

    func testDeselectedTemporaryCleanupRunsNoCommands() async {
        let script = MaintenanceScript([])
        let completion = await service(script).clean([])
        XCTAssertEqual(completion.completedCount, 0)
        XCTAssertTrue(completion.failures.isEmpty)
        let calls = await script.arguments()
        XCTAssertTrue(calls.isEmpty)
    }

    func testNativeHomebrewCleanupExcludesItsCacheAndParentFromQuarantine() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("tidy-combined-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let cache = home.appendingPathComponent("Library/Caches/Homebrew/downloads/blob")
        try fm.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: cache)
        let script = MaintenanceScript([result("Would remove: cached download"),
                                        result("/Users/test/.cache/uv"), result("/Users/test/Library/pnpm/store"), result()])
        let prepared = try await service(script).prepare()
        let managed = prepared.managedRoots(home: home, caches: [])
        let combined = CombinedScanner.systemJunk(home: home, systemLocations: [], applicationFolders: [],
                                                  systemLibrary: nil, managedPackageRoots: managed)
        XCTAssertFalse(combined.safePaths.permits(cache))
        let found = try await combined.scan { _ in }
        XCTAssertFalse(found.contains { cache.path.hasPrefix($0.url.path + "/") || $0.url == cache })
    }

}
