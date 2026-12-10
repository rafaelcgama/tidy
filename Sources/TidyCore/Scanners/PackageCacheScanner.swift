import Foundation

/// Disposable package downloads. uv and pnpm are maintained through their own pruning commands.
public struct PackageCacheScanner: CleaningScanner {
    public struct Cache: Sendable, Hashable {
        public let category: String
        public let relativePath: String

        public init(category: String, relativePath: String) {
            self.category = category
            self.relativePath = relativePath
        }
    }

    public static let caches: [Cache] = [
        Cache(category: "Homebrew cache", relativePath: "Library/Caches/Homebrew"),
        Cache(category: "npm cache", relativePath: ".npm/_cacache"),
        Cache(category: "npm cache", relativePath: ".cache/npm"),
        Cache(category: "Yarn cache", relativePath: "Library/Caches/Yarn"),
        Cache(category: "Yarn cache", relativePath: ".cache/yarn"),
        Cache(category: "pip cache", relativePath: "Library/Caches/pip"),
        Cache(category: "pip cache", relativePath: ".cache/pip"),
        Cache(category: "Cargo cache", relativePath: ".cargo/registry/cache"),
        Cache(category: "Gradle cache", relativePath: ".gradle/caches"),
        Cache(category: "Go download cache", relativePath: "go/pkg/mod/cache/download"),
        Cache(category: "CocoaPods cache", relativePath: "Library/Caches/CocoaPods"),
        Cache(category: "Conda packages", relativePath: ".conda/pkgs"),
    ]

    public let name = "Package caches"
    public let home: URL
    public let now: Date
    public let locations: [Cache]
    public let excludedRoots: [URL]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date(),
                additionalCaches: [Cache] = [], excludedRoots: [URL] = []) {
        self.home = home
        self.now = now
        self.excludedRoots = (excludedRoots + ["Library/Caches/uv", "Library/Caches/pnpm"].map { home.appendingPathComponent($0) })
            .map { $0.standardizedFileURL.resolvingSymlinksInPath() }
        let verified = additionalCaches.filter { cache in
            !cache.relativePath.hasPrefix("/") && !cache.relativePath.split(separator: "/").contains("..") &&
            PackageCacheDiscovery.relativeCachePath(home.appendingPathComponent(cache.relativePath), home: home) != nil
        }
        var seen: Set<String> = []
        locations = (Self.caches + verified).filter {
            seen.insert(home.appendingPathComponent($0.relativePath).standardizedFileURL.resolvingSymlinksInPath().path).inserted
        }
    }

    public var safePaths: SafePaths {
        SafePaths(allowedRoots: locations.compactMap { verifiedURL(for: $0) },
                  forbiddenRoots: SafePaths.defaultForbidden + excludedRoots)
    }

    public func scan(progress: @Sendable (ScanProgress) -> Void) async throws -> [ScanItem] {
        var items: [ScanItem] = []
        for cache in locations {
            try Task.checkCancellation()
            guard let url = verifiedURL(for: cache) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            progress(ScanProgress(completed: items.count, total: nil, currentPath: url.path))
            let usage = DiskUsage.usage(of: url)
            if usage.size > 0 {
                items.append(ScanItem(url: url, size: usage.size, category: cache.category,
                                      isSelected: !CacheUse.isInUse(lastModified: usage.lastModified, now: now),
                                      lastModified: usage.lastModified,
                                      caution: CacheUse.isInUse(lastModified: usage.lastModified, now: now)
                                        ? "Recently changed; it may still help speed up installs." : nil))
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    private func verifiedURL(for cache: Cache) -> URL? {
        let url = home.appendingPathComponent(cache.relativePath)
        let canonicalHome = home.standardizedFileURL.resolvingSymlinksInPath()
        let expected = canonicalHome.appendingPathComponent(cache.relativePath).standardizedFileURL.path
        let resolved = url.resolvingSymlinksInPath().path
        guard resolved == expected else { return nil }
        guard !excludedRoots.contains(where: { $0.path == resolved || $0.path.hasPrefix(resolved + "/") || resolved.hasPrefix($0.path + "/") }) else { return nil }
        return url
    }
}
