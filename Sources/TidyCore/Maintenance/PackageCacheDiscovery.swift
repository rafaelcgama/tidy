import Foundation

/// Only read-only location queries run during a scan. A failed query never prevents the normal scan.
public struct PackageCacheDiscovery: Sendable {
    public struct Report: Sendable {
        public var caches: [PackageCacheScanner.Cache] = []
        public var managedRoots: [URL] = []
        public var warnings: [String] = []
        public init() {}
    }

    let home: URL
    let executables: [PackageTool: URL]
    let runner: PackageCommandRunner

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                executables: [PackageTool: URL]? = nil, runner: PackageCommandRunner = .live) {
        self.home = home
        self.executables = executables ?? Dictionary(uniqueKeysWithValues:
            PackageTool.allCases.compactMap { tool in tool.executable(home: home).map { (tool, $0) } })
        self.runner = runner
    }

    public func discover() async -> Report {
        await withTaskGroup(of: Report.self) { group in
            for tool in [PackageTool.homebrew, .npm, .pip, .yarn, .uv, .pnpm] {
                guard let executable = executables[tool] else { continue }
                group.addTask { await discover(tool, executable: executable) }
            }
            var result = Report()
            for await part in group {
                result.caches += part.caches
                result.managedRoots += part.managedRoots
                result.warnings += part.warnings
            }
            result.caches.sort { $0.relativePath < $1.relativePath }
            result.warnings.sort()
            return result
        }
    }

    private func discover(_ tool: PackageTool, executable: URL) async -> Report {
        var report = Report()
        let arguments: [String]
        switch tool {
        case .homebrew: arguments = ["--cache"]
        case .npm: arguments = ["config", "get", "cache"]
        case .pip: arguments = ["cache", "dir"]
        case .yarn: arguments = ["cache", "dir", "--json"]
        case .uv: arguments = ["cache", "dir"]
        case .pnpm: arguments = ["store", "path"]
        }
        do {
            var result = try await runner.run(PackageInvocation(tool: tool, executable: executable,
                                                                arguments: arguments, home: home, timeout: 10))
            if tool == .yarn, result.status != 0 || Self.path(in: result.output) == nil {
                result = try await runner.run(PackageInvocation(tool: tool, executable: executable,
                                                                arguments: ["config", "get", "cacheFolder"], home: home, timeout: 10))
            }
            _ = try result.checked(tool)
            guard let path = Self.path(in: result.output) else {
                throw PackageToolError("The tool did not return an absolute cache path.")
            }
            guard !AutomaticScanScope.isPrivate(path, home: home) else {
                report.warnings = ["\(tool.name)'s store is in a personal folder or on another volume and was left alone."]
                return report
            }
            let root = URL(fileURLWithPath: path)
            if tool == .uv || tool == .pnpm {
                report.managedRoots = [root]
            } else {
                let cache = tool == .npm ? root.appendingPathComponent("_cacache") : root
                guard let relative = Self.relativeCachePath(cache, home: home) else {
                    report.warnings = ["\(tool.name)'s configured cache is outside the supported cache folders and was left alone."]
                    return report
                }
                report.caches = [PackageCacheScanner.Cache(category: "\(tool.name) cache", relativePath: relative)]
            }
        } catch {
            if tool == .uv || tool == .pnpm {
                report.managedRoots = [home.appendingPathComponent("Library/Caches")]
                report.warnings = ["Couldn't locate \(tool.name)'s store; shared user caches were left alone."]
            } else {
                report.warnings = ["Couldn't locate \(tool.name)'s configured cache; standard locations were still checked."]
            }
        }
        return report
    }

    /// Accept plain paths and Yarn Classic's JSON log response, ignoring banners and warnings.
    static func path(in output: String) -> String? {
        for line in output.split(separator: "\n").reversed() {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("/") { return text }
            if let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let value = object["data"] as? String, value.hasPrefix("/") { return value }
        }
        return nil
    }

    /// Configuration cannot turn Documents, a project, or a symlink to another folder into junk.
    /// Keep discovery confined to dedicated cache roots inside this user's home folder.
    static func relativeCachePath(_ url: URL, home: URL) -> String? {
        let base = home.standardizedFileURL.resolvingSymlinksInPath()
        let path = url.standardizedFileURL
        let resolved = path.resolvingSymlinksInPath()
        let canonicalPath = base.appendingPathComponent(
            path.path.hasPrefix(home.standardizedFileURL.path + "/")
                ? String(path.path.dropFirst(home.standardizedFileURL.path.count + 1)) : "__outside__")
        guard canonicalPath.standardizedFileURL.path == resolved.path,
              resolved.path.hasPrefix(base.path + "/") else { return nil }
        let relative = String(resolved.path.dropFirst(base.path.count + 1))
        let roots = ["Library/Caches/", ".cache/", ".npm/", ".yarn/"]
        guard roots.contains(where: { relative.hasPrefix($0) }), !relative.contains("\0") else { return nil }
        return relative
    }
}
