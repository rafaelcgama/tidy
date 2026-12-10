import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum PackageTool: String, CaseIterable, Identifiable, Sendable {
    case homebrew, npm, pip, yarn, uv, pnpm

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .homebrew: return "Homebrew"
        case .pip: return "pip"
        case .yarn: return "Yarn"
        default: return rawValue
        }
    }

    public func executable(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let names = self == .homebrew ? ["brew"] : self == .pip ? ["pip3", "pip"] : [rawValue]
        let directories = ["/opt/homebrew/bin", "/usr/local/bin", home.appendingPathComponent(".local/bin").path,
                           home.appendingPathComponent("Library/pnpm").path, home.appendingPathComponent(".npm-global/bin").path,
                           home.appendingPathComponent(".yarn/bin").path] +
            (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in directories.prefix(64) where directory.hasPrefix("/") {
            for name in names {
                let path = URL(fileURLWithPath: directory).appendingPathComponent(name)
                if Self.isTrustedExecutable(path) { return path }
            }
        }
        return nil
    }

    /// Do not launch tools out of another account's directories or world-writable search paths.
    static func isTrustedExecutable(_ url: URL) -> Bool {
        guard url.isFileURL, FileManager.default.isExecutableFile(atPath: url.path) else { return false }
        let resolved = url.resolvingSymlinksInPath()
        guard (try? FileManager.default.attributesOfItem(atPath: resolved.path)[.type] as? FileAttributeType) == .typeRegular else { return false }
        return trustedAncestors(of: resolved)
    }

    private static func trustedAncestors(of url: URL) -> Bool {
        var entry = url
        while true {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: entry.path),
                  let owner = (attributes[.ownerAccountID] as? NSNumber)?.uint32Value,
                  owner == 0 || owner == geteuid(),
                  let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue,
                  mode & 0o002 == 0 else { return false }
            if entry.path == "/" { return true }
            entry.deleteLastPathComponent()
        }
    }

    static func sanitizedEnvironment(_ input: [String: String], additionalDirectories: [String] = []) -> [String: String] {
        var result = input
        let loaders = Set(["ENV", "BASH_ENV", "NODE_OPTIONS", "PYTHONPATH", "PYTHONHOME", "PYTHONSTARTUP",
                           "RUBYOPT", "RUBYLIB", "PERL5OPT", "PERL5LIB"])
        for key in input.keys where key.hasPrefix("DYLD_") || key.hasPrefix("LD_") || loaders.contains(key) {
            result[key] = nil
        }
        var seen: Set<String> = []
        let candidates = additionalDirectories + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] +
            (input["PATH"] ?? "").split(separator: ":").map(String.init)
        result["PATH"] = candidates.prefix(128).filter { path in
            guard path.hasPrefix("/"), seen.insert(path).inserted else { return false }
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory else { return false }
            return trustedAncestors(of: url)
        }.joined(separator: ":")
        return result
    }

}

/// Homebrew updates and maintenance must not run against each other inside Tidy.
public actor PackageToolGate {
    public static let shared = PackageToolGate()
    private var busy: Set<PackageTool> = []

    public init() {}

    public func perform<T: Sendable>(_ tool: PackageTool,
                                     operation: @Sendable () async throws -> T) async throws -> T {
        guard !busy.contains(tool) else {
            throw PackageToolError("\(tool.name) is already busy in Tidy. Wait for that operation to finish, then try again.")
        }
        busy.insert(tool)
        defer { busy.remove(tool) }
        return try await operation()
    }
}

public struct PackageToolError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct PackageInvocation: Sendable {
    public let tool: PackageTool
    public let executable: URL
    public let arguments: [String]
    public let home: URL
    public let timeout: TimeInterval

    public init(tool: PackageTool, executable: URL, arguments: [String], home: URL, timeout: TimeInterval = 120) {
        self.tool = tool
        self.executable = executable
        self.arguments = arguments
        self.home = home
        self.timeout = timeout
    }
}

public struct PackageCommandRunner: Sendable {
    public let run: @Sendable (PackageInvocation) async throws -> Subprocess.Result

    public init(run: @escaping @Sendable (PackageInvocation) async throws -> Subprocess.Result) {
        self.run = run
    }

    public static let live = PackageCommandRunner { invocation in
        try await Task.detached { try execute(invocation) }.value
    }

    /// File-backed output avoids pipe deadlocks, including when a timed-out tool leaves a child alive.
    /// Nothing is sent through a shell. Commands get no stdin, so a prompt cannot silently hang the UI.
    private static func execute(_ invocation: PackageInvocation) throws -> Subprocess.Result {
        guard PackageTool.isTrustedExecutable(invocation.executable) else {
            throw PackageToolError("\(invocation.tool.name)'s executable isn't in a trusted local location.")
        }
        let fm = FileManager.default
        let directory = try SecureFileOps.privateTemporaryDirectory(prefix: "tidy-tool-")
        defer { try? fm.removeItem(at: directory) }
        let out = directory.appendingPathComponent("stdout")
        let err = directory.appendingPathComponent("stderr")
        guard fm.createFile(atPath: out.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              fm.createFile(atPath: err.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw PackageToolError("Couldn't capture \(invocation.tool.name)'s output.") }
        let output = try FileHandle(forWritingTo: out)
        let errors = try FileHandle(forWritingTo: err)
        defer { try? output.close(); try? errors.close() }

        let process = Process()
        process.executableURL = invocation.executable
        process.arguments = invocation.arguments
        process.currentDirectoryURL = invocation.home
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        var environment = PackageTool.sanitizedEnvironment(ProcessInfo.processInfo.environment,
                                                           additionalDirectories: [invocation.executable.deletingLastPathComponent().path])
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        environment["HOMEBREW_NO_ANALYTICS"] = "1"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        environment["NO_COLOR"] = "1"
        environment["npm_config_update_notifier"] = "false"
        environment["UV_NO_PROGRESS"] = "1"
        process.environment = environment
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        if exited.wait(timeout: .now() + invocation.timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            if exited.wait(timeout: .now() + 2) == .timedOut, process.isRunning {
                _ = kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            throw PackageToolError("\(invocation.tool.name) took too long and was stopped. If cleanup had started, some items may already have been removed. Review again before retrying.")
        }
        func read(_ url: URL) throws -> String {
            let size = (try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size <= 4 * 1024 * 1024 else {
                throw PackageToolError("\(invocation.tool.name) returned too much output to display. Check its result in Terminal.")
            }
            return String(decoding: try Data(contentsOf: url), as: UTF8.self)
        }
        return Subprocess.Result(status: process.terminationStatus, output: try read(out), errors: try read(err))
    }
}

extension Subprocess.Result {
    public var combinedOutput: String {
        [output, errors].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func checked(_ tool: PackageTool) throws -> Subprocess.Result {
        guard status == 0 else {
            let detail = String(combinedOutput.suffix(8_000))
            throw PackageToolError("\(tool.name) stopped with exit code \(status)." + (detail.isEmpty ? "" : "\n\(detail)"))
        }
        return self
    }
}
