import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A release from Tidy's own repository. GitHub's digest is checked before mounting an installer.
public struct TidyRelease: Equatable, Sendable {
    public let version: String
    public let build: Int
    public let notes: String
    public let downloadURL: URL
    public let pageURL: URL
    public let sha256: String?
    public let assetSize: Int64?

    public static let repository = "rafaelcgama/tidy"
    public static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let diskImageName = "Tidy.dmg"
    public static let maximumDownloadBytes: Int64 = 128 * 1024 * 1024

    public init(version: String, build: Int, notes: String, downloadURL: URL, pageURL: URL,
                sha256: String? = nil, assetSize: Int64? = nil) {
        self.version = version
        self.build = build
        self.notes = notes
        self.downloadURL = downloadURL
        self.pageURL = pageURL
        self.sha256 = sha256
        self.assetSize = assetSize
    }

    public static func parse(_ json: Data) -> TidyRelease? {
        struct Reply: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
                let digest: String?
                let size: Int64?
            }
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: URL
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        guard json.count <= 1 << 20,
              let reply = try? JSONDecoder().decode(Reply.self, from: json),
              reply.draft != true, reply.prerelease != true,
              reply.tag_name.hasPrefix("build-"),
              let build = Int(reply.tag_name.dropFirst("build-".count)), build > 0,
              let image = reply.assets.first(where: { $0.name == diskImageName }),
              expectedURL(image.browser_download_url, path: "/\(repository)/releases/download/\(reply.tag_name)/\(diskImageName)"),
              expectedURL(reply.html_url, path: "/\(repository)/releases/tag/\(reply.tag_name)"),
              let digest = image.digest, digest.hasPrefix("sha256:"),
              let hash = validHash(String(digest.dropFirst(7))),
              let size = image.size, size > 0, size <= maximumDownloadBytes
        else { return nil }
        let title = reply.name ?? ""
        let version = title.hasPrefix("Tidy ") ? String(title.dropFirst("Tidy ".count)) : title
        return TidyRelease(version: version.isEmpty ? String(build) : version, build: build,
                           notes: (reply.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                           downloadURL: image.browser_download_url, pageURL: reply.html_url,
                           sha256: hash, assetSize: size)
    }

    private static func expectedURL(_ url: URL, path: String) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "github.com" &&
        (url.port == nil || url.port == 443) && url.user == nil && url.password == nil &&
        url.query == nil && url.fragment == nil && url.path == path
    }

    private static func validHash(_ value: String) -> String? {
        let lowered = value.lowercased()
        guard lowered.utf8.count == 64, lowered.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return lowered
    }

    /// The hash covers the exact disk image, before hdiutil or any downloaded code is invoked.
    public func verifyDownload(at file: URL, statusCode: Int, responseURL: URL?) throws {
        guard (200..<300).contains(statusCode), responseURL?.scheme?.lowercased() == "https" else {
            throw VerificationFailure("The installer download did not finish over a secure connection.")
        }
        guard let sha256, let hash = Self.validHash(sha256),
              let assetSize, assetSize > 0, assetSize <= Self.maximumDownloadBytes else {
            throw VerificationFailure("This release has no usable checksum or size. Install it manually only after verifying its source.")
        }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
        guard size == assetSize else { throw VerificationFailure("The installer size doesn't match the release. Nothing was installed.") }
        guard try SHA256Hasher.hex(ofFileAt: file) == hash else {
            throw VerificationFailure("The installer checksum doesn't match the release. Nothing was installed.")
        }
    }

    public func isNewer(thanBuild installed: Int?) -> Bool {
        guard let installed else { return false }
        return build > installed
    }

    public func versionNames(installedVersion: String?, installedBuild: Int?) -> (available: String, installed: String?) {
        guard let installedVersion, installedVersion == version, let installedBuild else {
            return (version, installedVersion)
        }
        return ("\(version) (\(build))", "\(installedVersion) (\(installedBuild))")
    }

    public static func latest(fetch: @Sendable (URL) async throws -> (Data, Int)) async throws -> TidyRelease? {
        let (data, status) = try await fetch(latestURL)
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw CheckFailed(status: status) }
        guard let release = parse(data) else {
            throw VerificationFailure("The latest release metadata couldn't be verified. Try again later or inspect the release page.")
        }
        return release
    }

    #if os(macOS)
    public static func latest() async throws -> TidyRelease? {
        try await latest { try await UpdateNetwork.data(from: $0, maximumBytes: 1 << 20, accept: "application/vnd.github+json") }
    }
    #endif

    public struct CheckFailed: Error, LocalizedError {
        public let status: Int
        public var errorDescription: String? { "GitHub answered with status \(status). Try again later." }
    }

    public struct VerificationFailure: Error, LocalizedError {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }
}
