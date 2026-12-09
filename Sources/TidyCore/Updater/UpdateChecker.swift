import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct AvailableUpdate: Identifiable, Sendable {
    public let app: InstalledApp
    public let currentVersion: String
    public let item: AppcastItem

    public var id: String { app.id }
}

/// Checks apps that update with Sparkle against their appcasts. Read-only: it never installs anything.
public struct SparkleUpdateChecker: Sendable {
    public let fetch: @Sendable (URL) async throws -> Data

    public init(fetch: @escaping @Sendable (URL) async throws -> Data) {
        self.fetch = fetch
    }

    #if os(macOS)
    public init() {
        self.init { url in
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            let (data, _) = try await URLSession.shared.data(for: request)
            return data
        }
    }
    #endif

    /// The running system's version, such as "14.5.0", for `check(_:osVersion:)`.
    public static var currentOSVersion: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    /// Apps whose feed offers a newer version than the one installed. Feeds that fail are skipped.
    public func check(_ apps: [InstalledApp], osVersion: String) async -> [AvailableUpdate] {
        await withTaskGroup(of: AvailableUpdate?.self) { group in
            for app in apps {
                guard let feed = app.sparkleFeedURL, feed.scheme == "https" || feed.scheme == "http" else { continue }
                group.addTask {
                    guard let data = try? await fetch(feed),
                          let latest = AppcastParser.latest(in: AppcastParser.parse(data), osVersion: osVersion)
                    else { return nil }
                    let current = app.buildVersion ?? app.version ?? "0"
                    guard VersionComparator.isNewer(latest.version, than: current) else { return nil }
                    return AvailableUpdate(app: app, currentVersion: app.version ?? current, item: latest)
                }
            }
            var updates: [AvailableUpdate] = []
            for await update in group {
                if let update { updates.append(update) }
            }
            return updates.sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
        }
    }
}

/// Homebrew casks with newer versions, from `brew outdated --cask --json=v2`.
public struct OutdatedCask: Identifiable, Hashable, Sendable {
    public let token: String
    public let installedVersion: String
    public let currentVersion: String

    public var id: String { token }

    public static func parse(_ json: Data) -> [OutdatedCask] {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]]
        else { return [] }
        return casks.compactMap { cask in
            guard let token = cask["name"] as? String, let current = cask["current_version"] as? String else { return nil }
            let installed = (cask["installed_versions"] as? [String])?.last ?? "?"
            return OutdatedCask(token: token, installedVersion: installed, currentVersion: current)
        }
        .sorted { $0.token < $1.token }
    }
}

public struct HomebrewPackage: Identifiable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case cask, formula
    }

    public let token: String
    public let installedVersion: String
    public let currentVersion: String
    public let kind: Kind
    public let isPinned: Bool

    public var id: String { "\(kind.rawValue):\(token)" }

    public static func parse(_ data: Data) throws -> [HomebrewPackage] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        return packages(response.casks, kind: .cask) + packages(response.formulae, kind: .formula)
    }

    private static func packages(_ entries: [Entry], kind: Kind) -> [HomebrewPackage] {
        entries.map {
            HomebrewPackage(token: $0.name, installedVersion: $0.installed_versions.joined(separator: ", "),
                            currentVersion: $0.current_version, kind: kind, isPinned: $0.pinned ?? false)
        }
        .sorted { $0.token < $1.token }
    }

    private struct Response: Decodable {
        let formulae: [Entry]
        let casks: [Entry]
    }

    private struct Entry: Decodable {
        let name: String
        let installed_versions: [String]
        let current_version: String
        let pinned: Bool?
    }
}

public enum Homebrew {
    /// Where brew lives on Apple silicon and Intel Macs.
    public static var executable: URL? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public struct Failure: Error, LocalizedError {
        public let status: Int32
        /// The end of what brew printed as errors, if anything.
        public var detail: String = ""
        public var errorDescription: String? {
            detail.isEmpty ? "Homebrew stopped with exit code \(status). Try the same command in Terminal to see why." : detail
        }
    }

    /// Runs brew with arguments and returns its standard output.
    /// With `requireSuccess`, a non-zero exit status throws.
    public static func run(_ arguments: [String], requireSuccess: Bool = true) async throws -> Data {
        guard let brew = executable else { throw CocoaError(.fileNoSuchFile) }
        let process = Process()
        process.executableURL = brew
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        return try await withCheckedThrowingContinuation { continuation in
            // Read both until brew closes them, so a large reply can't fill a pipe and stall it.
            DispatchQueue.global().async {
                let errorData = ErrorOutput()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errorData.data = errors.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                if requireSuccess, process.terminationStatus != 0 {
                    let lines = String(decoding: errorData.data, as: UTF8.self)
                        .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    continuation.resume(throwing: Failure(status: process.terminationStatus,
                                                          detail: lines.suffix(3).joined(separator: "\n")))
                } else {
                    continuation.resume(returning: data)
                }
            }
        }
    }

    /// What brew printed as errors; written by one reader, read after it's done.
    private final class ErrorOutput: @unchecked Sendable {
        var data = Data()
    }

    /// The listing is greedy: it includes casks marked as updating themselves, such as gcloud-cli,
    /// whose own updater often never runs.
    public static func outdatedCasks() async throws -> [OutdatedCask] {
        OutdatedCask.parse(try await run(["outdated", "--cask", "--greedy", "--json=v2"]))
    }

    public static func outdatedPackages() async throws -> [HomebrewPackage] {
        try HomebrewPackage.parse(await run(outdatedArguments))
    }

    public static func upgrade(_ packages: [HomebrewPackage]) async throws {
        for kind in HomebrewPackage.Kind.allCases {
            let arguments = upgradeArguments(packages, kind: kind)
            if !arguments.isEmpty { _ = try await run(arguments) }
        }
    }

    /// Updates one cask. Greedy like the listing, or brew would skip the self-updating casks it shows.
    public static func upgrade(_ token: String) async throws {
        _ = try await run(upgradeArguments(token))
    }

    static let outdatedArguments = ["outdated", "--greedy", "--json=v2"]

    /// Batch one package kind at a time so a formula and cask with the same name stay distinct.
    static func upgradeArguments(_ packages: [HomebrewPackage], kind: HomebrewPackage.Kind) -> [String] {
        let eligible = packages.filter { $0.kind == kind && !$0.isPinned }
        guard !eligible.isEmpty else { return [] }
        let options = kind == .cask ? ["--cask", "--greedy"] : ["--formula"]
        return ["upgrade"] + options + ["--"] + eligible.map(\.token)
    }

    static func upgradeArguments(_ token: String) -> [String] {
        ["upgrade", "--cask", "--greedy", token]
    }
}
