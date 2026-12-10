import XCTest
@testable import TidyCore

final class PackageCacheDiscoveryTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func write(_ relative: String) throws {
        let file = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64).write(to: file)
    }

    private func discovery(_ tool: PackageTool, output: String, status: Int32 = 0) -> PackageCacheDiscovery {
        PackageCacheDiscovery(home: home, executables: [tool: URL(fileURLWithPath: "/fake/tool")],
                              runner: PackageCommandRunner { _ in
            Subprocess.Result(status: status, output: output, errors: status == 0 ? "" : "failed")
        })
    }

    func testConfiguredCacheInsideCacheFoldersIsIncludedInTheReportAndAllowlist() async throws {
        try write(".cache/custom-pip/http-v2/entry")
        let path = home.appendingPathComponent(".cache/custom-pip").path
        let report = await discovery(.pip, output: path + "\n").discover()
        XCTAssertTrue(report.warnings.isEmpty)
        XCTAssertEqual(report.caches.map(\.relativePath), [".cache/custom-pip"])
        let scanner = PackageCacheScanner(home: home, additionalCaches: report.caches)
        let items = try await scanner.scan { _ in }
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.category, "pip cache")
        XCTAssertFalse(items.first!.isSelected, "Recently used caches stay unchecked")
        XCTAssertTrue(scanner.safePaths.permits(home.appendingPathComponent(".cache/custom-pip/http-v2/entry")))
    }

    func testNpmDiscoveryOnlyAddsTheContentCache() async throws {
        let path = home.appendingPathComponent(".cache/custom-npm").path
        let report = await discovery(.npm, output: path).discover()
        XCTAssertEqual(report.caches.map(\.relativePath), [".cache/custom-npm/_cacache"])
        let scanner = PackageCacheScanner(home: home, additionalCaches: report.caches)
        XCTAssertFalse(scanner.safePaths.permits(home.appendingPathComponent(".cache/custom-npm/_logs")))
    }

    func testYarnClassicJSONAndModernCacheFolderResponses() async throws {
        let path = home.appendingPathComponent(".cache/custom-yarn").path
        let json = String(decoding: try JSONSerialization.data(withJSONObject: ["type": "log", "data": path]), as: UTF8.self)
        let classic = await discovery(.yarn, output: json).discover()
        XCTAssertEqual(classic.caches.map(\.relativePath), [".cache/custom-yarn"])
        let runner = PackageCommandRunner { invocation in
            if invocation.arguments == ["cache", "dir", "--json"] {
                return Subprocess.Result(status: 1, output: "", errors: "Unsupported command")
            }
            XCTAssertEqual(invocation.arguments, ["config", "get", "cacheFolder"])
            return Subprocess.Result(status: 0, output: path, errors: "")
        }
        let modern = await PackageCacheDiscovery(home: home, executables: [.yarn: URL(fileURLWithPath: "/fake/yarn")], runner: runner).discover()
        XCTAssertEqual(modern.caches.map(\.relativePath), [".cache/custom-yarn"])
    }

    func testConfigurationCannotTurnPersonalFilesOrAProjectIntoACache() async throws {
        for relative in ["", "Documents", "Projects/web", "Library/Caches", ".cache"] {
            let path = relative.isEmpty ? home.path : home.appendingPathComponent(relative).path
            let report = await discovery(.pip, output: path).discover()
            XCTAssertTrue(report.caches.isEmpty, relative)
            XCTAssertFalse(report.warnings.isEmpty, relative)
        }
        let outside = await discovery(.pip, output: "/Library/Caches/pip").discover()
        XCTAssertTrue(outside.caches.isEmpty)
    }

    func testSymlinkedCachesNeverGrantAccessToProjectFiles() async throws {
        try write("Projects/important/file")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cache"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cache/pip"),
                                                   withDestinationURL: home.appendingPathComponent("Projects/important"))
        let report = await discovery(.pip, output: home.appendingPathComponent(".cache/pip").path).discover()
        XCTAssertTrue(report.caches.isEmpty)
        let scanner = PackageCacheScanner(home: home)
        let items = try await scanner.scan { _ in }
        XCTAssertTrue(items.isEmpty)
        XCTAssertFalse(scanner.safePaths.permits(home.appendingPathComponent("Projects/important/file")))
    }

    func testUvAndPnpmAreProtectedFromGenericCacheCleanupIncludingNestedStores() async throws {
        for name in ["uv", "pnpm", "shared/developer-store", "regular"] {
            try write("Library/Caches/\(name)/entry")
        }
        let managed = home.appendingPathComponent("Library/Caches/shared/developer-store")
        let combined = CombinedScanner.systemJunk(home: home, systemLocations: [], applicationFolders: [], systemLibrary: nil,
                                                   managedPackageRoots: [managed])
        let scanner = try XCTUnwrap(combined.scanners.compactMap { $0 as? SystemJunkScanner }.first)
        let items = try await scanner.scan { _ in }
        XCTAssertEqual(items.map(\.url.lastPathComponent), ["regular"])
        XCTAssertFalse(PackageCacheScanner.caches.contains { $0.category == "pnpm store" })

        try write("Library/Caches/Homebrew/uv/entry")
        let packageScanner = PackageCacheScanner(home: home, excludedRoots: [home.appendingPathComponent("Library/Caches/Homebrew/uv")])
        let packages = try await packageScanner.scan { _ in }
        XCTAssertFalse(packages.contains { $0.category == "Homebrew cache" })
    }

    func testNativeStoreDiscoveryNeverOffersTheStoreForQuarantine() async throws {
        for tool in [PackageTool.uv, .pnpm] {
            let path = home.appendingPathComponent(".cache/\(tool.rawValue)").path
            let report = await discovery(tool, output: path).discover()
            XCTAssertTrue(report.caches.isEmpty)
            XCTAssertEqual(report.managedRoots, [URL(fileURLWithPath: path)])
        }
    }

    func testDiscoveryErrorsKeepStandardCacheScanningAvailable() async throws {
        try write(".npm/_cacache/entry")
        let report = await discovery(.pip, output: "bad response", status: 1).discover()
        XCTAssertFalse(report.warnings.isEmpty)
        let scanner = PackageCacheScanner(home: home, additionalCaches: report.caches)
        let items = try await scanner.scan { _ in }
        XCTAssertEqual(items.map(\.category), ["npm cache"])
    }
}
