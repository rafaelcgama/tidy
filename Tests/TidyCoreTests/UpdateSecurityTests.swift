import XCTest
@testable import TidyCore
#if os(macOS)
import Security
#endif

final class UpdateSecurityTests: XCTestCase {
    var folder: URL!
    let payload = Data("installer fixture".utf8)
    let tag = "build-202612091229"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func metadata(download: String? = nil, digest: String? = nil, size: Int64? = nil,
                          page: String? = nil, includeDigest: Bool = true) throws -> Data {
        var asset: [String: Any] = [
            "name": "Tidy.dmg",
            "browser_download_url": download ?? "https://github.com/rafaelcgama/tidy/releases/download/\(tag)/Tidy.dmg",
            "size": size ?? Int64(payload.count)
        ]
        if includeDigest { asset["digest"] = digest ?? "sha256:\(SHA256Hasher.hex(of: payload))" }
        return try JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "name": "Tidy 1.1.0",
            "html_url": page ?? "https://github.com/rafaelcgama/tidy/releases/tag/\(tag)",
            "assets": [asset]
        ])
    }

    func testOnlyTheExpectedRepositoryAndSecureInstallerURLAreAccepted() throws {
        XCTAssertNotNil(TidyRelease.parse(try metadata()))
        let urls = [
            "http://github.com/rafaelcgama/tidy/releases/download/\(tag)/Tidy.dmg",
            "https://github.com.evil.invalid/rafaelcgama/tidy/releases/download/\(tag)/Tidy.dmg",
            "https://github.com/attacker/tidy/releases/download/\(tag)/Tidy.dmg",
            "https://user:password@github.com/rafaelcgama/tidy/releases/download/\(tag)/Tidy.dmg",
            "https://github.com/rafaelcgama/tidy/releases/download/another-tag/Tidy.dmg",
            "file:///tmp/Tidy.dmg"
        ]
        for url in urls { XCTAssertNil(TidyRelease.parse(try metadata(download: url)), url) }
        XCTAssertNil(TidyRelease.parse(try metadata(page: "https://evil.invalid/release")))
    }

    func testMissingMalformedAndOversizedMetadataCannotOfferAnUpdate() throws {
        XCTAssertNil(TidyRelease.parse(try metadata(includeDigest: false)))
        for hash in ["sha256:wrong", "sha256:" + String(repeating: "z", count: 64), "md5:" + String(repeating: "a", count: 64)] {
            XCTAssertNil(TidyRelease.parse(try metadata(digest: hash)))
        }
        XCTAssertNil(TidyRelease.parse(try metadata(size: 0)))
        XCTAssertNil(TidyRelease.parse(try metadata(size: TidyRelease.maximumDownloadBytes + 1)))
    }

    func testDownloadedInstallerMustMatchItsPublishedBytesBeforeUse() throws {
        let release = try XCTUnwrap(TidyRelease.parse(metadata()))
        let file = folder.appendingPathComponent("download.dmg")
        try payload.write(to: file)
        let cdn = URL(string: "https://release-assets.githubusercontent.com/asset")!
        XCTAssertNoThrow(try release.verifyDownload(at: file, statusCode: 200, responseURL: cdn))
        XCTAssertThrowsError(try release.verifyDownload(at: file, statusCode: 404, responseURL: cdn))
        XCTAssertThrowsError(try release.verifyDownload(at: file, statusCode: 200, responseURL: URL(string: "http://example.invalid/download")))
        try Data(repeating: 0, count: payload.count).write(to: file)
        XCTAssertThrowsError(try release.verifyDownload(at: file, statusCode: 200, responseURL: cdn)) { error in
            XCTAssertTrue(error.localizedDescription.contains("checksum"))
        }
        try Data("short".utf8).write(to: file)
        XCTAssertThrowsError(try release.verifyDownload(at: file, statusCode: 200, responseURL: cdn)) { error in
            XCTAssertTrue(error.localizedDescription.contains("size"))
        }
    }

    func testUnverifiedLatestReleaseIsAnErrorRatherThanUpToDate() async throws {
        let data = try metadata(includeDigest: false)
        do {
            _ = try await TidyRelease.latest { _ in (data, 200) }
            XCTFail("An unverifiable release must not look like an up-to-date install")
        } catch {
            XCTAssertTrue(error is TidyRelease.VerificationFailure)
        }
    }

    private func replacement() throws -> AppReplacementPlan {
        let current = folder.appendingPathComponent("Tidy's $(touch SHOULD_NOT_EXIST).app")
        let staged = folder.appendingPathComponent(".Tidy-update-test.app")
        for (app, contents) in [(current, "old"), (staged, "new")] {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: app.appendingPathComponent("contents"))
        }
        return try AppReplacementPlan(current: current, staged: staged)
    }

    private func run(_ plan: AppReplacementPlan, opener: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = try plan.arguments(waitingFor: Int32.max, opener: opener)
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testReplacementHandlesQuotedPathsWithoutShellExpansionAndLeavesNoBackup() throws {
        let plan = try replacement()
        XCTAssertEqual(try run(plan, opener: "/usr/bin/true"), 0)
        XCTAssertEqual(try String(contentsOf: plan.current.appendingPathComponent("contents")), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.staged.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("SHOULD_NOT_EXIST").path))
    }

    func testFailedLaunchRestoresTheOldAppAndRemovesTheFailedStagingCopy() throws {
        let plan = try replacement()
        XCTAssertNotEqual(try run(plan, opener: "/usr/bin/false"), 0)
        XCTAssertEqual(try String(contentsOf: plan.current.appendingPathComponent("contents")), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.staged.path))
    }

    func testMissingStagedCopyRestoresTheOldApp() throws {
        let plan = try replacement()
        try FileManager.default.removeItem(at: plan.staged)
        XCTAssertNotEqual(try run(plan, opener: "/usr/bin/true"), 0)
        XCTAssertEqual(try String(contentsOf: plan.current.appendingPathComponent("contents")), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backup.path))
    }

    func testReplacementRejectsUnexpectedPathsAndProcessIdentities() throws {
        let plan = try replacement()
        XCTAssertThrowsError(try AppReplacementPlan(current: plan.current, staged: folder.appendingPathComponent("Other.app")))
        XCTAssertThrowsError(try AppReplacementPlan(current: plan.current, staged: folder.appendingPathComponent("sub/.Tidy-update-other.app")))
        XCTAssertThrowsError(try plan.arguments(waitingFor: 0))
    }

    func testUntrustedAppcastLinksEntitiesAndOversizedDocumentsAreIgnored() {
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><enclosure sparkle:version="2" url="file:///tmp/evil.app"/>
        <sparkle:releaseNotesLink>shortcuts://run-shortcut?name=evil</sparkle:releaseNotesLink></item></channel></rss>
        """
        let items = AppcastParser.parse(Data(xml.utf8))
        XCTAssertEqual(items.count, 1)
        XCTAssertNil(items.first?.downloadURL)
        XCTAssertNil(items.first?.releaseNotesURL)
        let entity = """
        <!DOCTYPE rss [<!ENTITY content "expanded">]><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item><sparkle:version>2</sparkle:version><title>&content;</title></item></channel></rss>
        """
        XCTAssertTrue(AppcastParser.parse(Data(entity.utf8)).isEmpty)
        XCTAssertTrue(AppcastParser.parse(Data(repeating: 32, count: 2 * 1024 * 1024 + 1)).isEmpty)
    }

    #if os(macOS)
    func testSigningRequirementsRejectInjectedMetadata() {
        let valid = CodeSigning.requirement(identifier: "com.example.tidy.helper", team: "ABC123DEF4")
        var requirement: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(valid as CFString, [], &requirement), errSecSuccess)
        for (identifier, team) in [
            ("com.example.tidy\" or true", "ABC123DEF4"),
            ("com.example.tidy", "TEAM\" or true"),
            ("", "ABC123DEF4")
        ] {
            XCTAssertEqual(CodeSigning.requirement(identifier: identifier, team: team), "never")
        }
        XCTAssertEqual(SecRequirementCreateWithString("never" as CFString, [], &requirement), errSecSuccess)
    }
    #endif

    func testBundledScannerVersionAndOverflowingRegexLengths() {
        XCTAssertEqual(YaraRules.engineVersion, "4.6.0")
        for pattern in ["/a{2147483648}/", "{ 00 [2147483648] 01 }"] {
            let text = "rule invalid { strings: $a = \(pattern) condition: $a }"
            XCTAssertThrowsError(try YaraRules([.init(namespace: "regression", text: text)]))
        }
    }

    func testToolSearchRejectsWorldWritablePathsAndStripsCodeLoadingEnvironment() throws {
        let bin = folder.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let executable = bin.appendingPathComponent("uv")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        XCTAssertTrue(PackageTool.isTrustedExecutable(executable))
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: bin.path)
        XCTAssertFalse(PackageTool.isTrustedExecutable(executable))
        let environment = PackageTool.sanitizedEnvironment([
            "PATH": bin.path + ":relative:/usr/bin", "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib",
            "NODE_OPTIONS": "--require /tmp/evil.js", "BASH_ENV": "/tmp/evil.sh",
            "UV_CACHE_DIR": "/Users/test/.cache/uv"
        ])
        XCTAssertNil(environment["DYLD_INSERT_LIBRARIES"])
        XCTAssertNil(environment["NODE_OPTIONS"])
        XCTAssertNil(environment["BASH_ENV"])
        XCTAssertFalse(environment["PATH"]!.components(separatedBy: ":").contains(bin.path))
        XCTAssertEqual(environment["UV_CACHE_DIR"], "/Users/test/.cache/uv")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
    }

}
