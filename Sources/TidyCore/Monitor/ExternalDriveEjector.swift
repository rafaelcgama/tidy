import Foundation

/// One user-initiated pass over mounted storage.
public struct ExternalDriveEjector: Sendable {
    enum Target: Hashable, Sendable {
        case disk(bsd: String, registryID: UInt64, image: Bool)
        case volume(path: String, id: UInt64)
        case unknown(path: String)
    }

    public struct Drive: Equatable, Sendable {
        let target: Target
        public let name: String
        var volumes: [MountedVolume] = []
        public var identifier: String {
            switch target {
            case .disk(let bsd, _, _): return bsd
            case .volume(let path, _), .unknown(let path): return path
            }
        }
    }

    struct MountedVolume: Equatable, Sendable {
        let bsd: String
        let fsid: UInt64
    }

    public struct FailedDrive: Equatable, Sendable {
        public let drive: Drive
        public let reason: String
    }

    public struct Result: Sendable {
        public let ejected: [Drive]
        public let failed: [FailedDrive]
        public let remaining: [Drive]
        public let verificationError: String?

        public var safeToUnplug: Bool {
            !ejected.isEmpty && failed.isEmpty && remaining.isEmpty && verificationError == nil
        }

        public var feedback: String {
            var lines: [String] = []
            if !ejected.isEmpty { lines.append("Ejected \(ejected.map(\.name).joined(separator: ", ")).") }
            for failure in failed { lines.append("\(failure.drive.name): \(failure.reason)") }
            let pending = remaining.filter { drive in !failed.contains { $0.drive.target == drive.target } }
            for drive in pending {
                lines.append("\(drive.name) is still mounted. Try Eject All again.")
            }
            if let verificationError { lines.append("Couldn’t verify the result. \(verificationError)") }
            return lines.isEmpty ? "No mounted storage to eject." : lines.joined(separator: "\n")
        }
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private let inventory: @Sendable () throws -> [Drive]
    private let startup: @Sendable () throws -> Set<String>
    private let eject: @Sendable (Drive) throws -> Void

    public init(diskutil: URL = URL(fileURLWithPath: "/usr/sbin/diskutil")) {
        self.init(inventory: { try MountedDevices.inventory() }, startup: {
            // Query only the startup volume, including every backing store in a Fusion configuration.
            let reply = try Subprocess.run(diskutil, ["info", "-plist", "/"])
            guard reply.status == 0 else { throw Failure("Couldn’t identify the startup drive.") }
            return try Self.startupDisks(Data(reply.output.utf8))
        }, eject: { try MountedDevices.eject($0) })
    }

    init(inventory: @escaping @Sendable () throws -> [Drive],
         startup: @escaping @Sendable () throws -> Set<String>,
         eject: @escaping @Sendable (Drive) throws -> Void) {
        self.inventory = inventory
        self.startup = startup
        self.eject = eject
    }

    public func ejectAll() throws -> Result {
        let initial = try inventory()
        var completed: [Drive] = []
        var failed: [FailedDrive] = []
        // A failure resolving the boot disk blocks whole-disk requests only.
        let protected = initial.contains { if case .disk = $0.target { return true }; return false }
            ? Swift.Result(catching: startup) : .success([])
        for drive in initial {
            do {
                switch drive.target {
                case .unknown: throw Failure("Check this volume in Finder before unplugging.")
                case .disk(let bsd, _, _):
                    guard try !protected.get().contains(bsd) else {
                        throw Failure("This Mac is running from this drive. Keep it connected.")
                    }
                case .volume: break
                }
                // Never substitute a newly connected device with the same name, mount point or disk number.
                guard try inventory().contains(where: { $0.target == drive.target }) else { continue }
                try eject(drive)
                completed.append(drive)
            } catch {
                failed.append(FailedDrive(drive: drive, reason: error.localizedDescription))
            }
        }
        do {
            let remaining = try inventory()
            let stillMounted = Set(remaining.map(\.target))
            return Result(ejected: completed.filter { !stillMounted.contains($0.target) }, failed: failed,
                          remaining: remaining, verificationError: nil)
        } catch {
            return Result(ejected: [], failed: failed, remaining: [], verificationError: error.localizedDescription)
        }
    }

    static func startupDisks(_ data: Data) throws -> Set<String> {
        let failure = Failure("Couldn’t identify every disk used to start this Mac. Keep the drive connected.")
        guard let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { throw failure }
        let identifiers: [String]
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]], !stores.isEmpty {
            identifiers = try stores.map {
                guard let bsd = $0["APFSPhysicalStore"] as? String else { throw failure }
                return bsd
            }
        } else {
            guard info["APFSContainerReference"] == nil, info["VirtualOrPhysical"] as? String == "Physical",
                  let bsd = (info["ParentWholeDisk"] ?? info["DeviceIdentifier"]) as? String else { throw failure }
            identifiers = [bsd]
        }
        return try Set(identifiers.map {
            guard $0.range(of: #"^disk[0-9]+(?:s[0-9]+)*\z"#, options: .regularExpression) != nil else { throw failure }
            return "disk" + $0.dropFirst(4).prefix(while: \.isNumber)
        })
    }
}
