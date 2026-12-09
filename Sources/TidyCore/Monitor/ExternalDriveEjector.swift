import Foundation

/// Ejects whole external physical drives, including all partitions and APFS volumes.
/// Uses macOS's normal ejection request: busy drives are never force-unmounted.
public struct ExternalDriveEjector: Sendable {
    public struct Drive: Equatable, Sendable {
        public let identifier: String
        public let name: String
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
    }

    private struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let run: @Sendable ([String]) throws -> Subprocess.Result

    public init(diskutil: URL = URL(fileURLWithPath: "/usr/sbin/diskutil")) {
        self.init { try Subprocess.run(diskutil, $0) }
    }

    /// A stand-in for diskutil lets tests exercise failures without touching any real drive.
    init(run: @escaping @Sendable ([String]) throws -> Subprocess.Result) {
        self.run = run
    }

    /// Blocks while macOS flushes files and asks apps to release each drive; run off the main thread.
    public func ejectAll() throws -> Result {
        let drives = try inventory()
        guard !drives.isEmpty else {
            return Result(ejected: [], failed: [], remaining: [], verificationError: nil)
        }
        // A Mac can start from an external disk. Resolve its physical stores rather than
        // assuming disk0 (or the APFS container's synthetic disk) is the startup drive.
        let startup = try startupDisks()
        var ejected: [Drive] = []
        var failed: [FailedDrive] = []
        for var drive in drives {
            do {
                guard !startup.contains(drive.identifier) else {
                    throw Failure(message: "This is the startup drive and must stay connected.")
                }
                // Devices can change during the operation, so check again just before ejection.
                let info = try dictionary(["info", "-plist", "/dev/\(drive.identifier)"])
                guard info["DeviceIdentifier"] as? String == drive.identifier,
                      info["Internal"] as? Bool == false,
                      info["WholeDisk"] as? Bool == true,
                      info["VirtualOrPhysical"] as? String == "Physical" else {
                    throw Failure(message: "macOS could not confirm this is an external physical drive.")
                }
                if drive.name == drive.identifier, let name = info["MediaName"] as? String, !name.isEmpty {
                    drive = Drive(identifier: drive.identifier, name: name)
                }
                // `eject` unmounts every volume on the physical disk first. Never pass `force`.
                let reply = try run(["eject", "/dev/\(drive.identifier)"])
                guard reply.status == 0 else {
                    throw Failure(message: Self.detail(reply, fallback: "The drive may be in use."))
                }
                ejected.append(drive)
            } catch {
                failed.append(FailedDrive(drive: drive, reason: error.localizedDescription))
            }
        }
        // A successful eject takes the media offline, but its physical device may still
        // appear in diskutil's inventory until the cable is removed. Trust the completed
        // ejection; the rescan only finds drives that haven't been successfully ejected.
        do {
            let ejectedIDs = Set(ejected.map(\.identifier))
            let remaining = try inventory().filter { !ejectedIDs.contains($0.identifier) }
            return Result(ejected: ejected, failed: failed, remaining: remaining, verificationError: nil)
        } catch {
            return Result(ejected: ejected, failed: failed, remaining: [], verificationError: error.localizedDescription)
        }
    }

    private func inventory() throws -> [Drive] {
        let plist = try dictionary(["list", "-plist", "external", "physical"])
        guard let disks = plist["AllDisksAndPartitions"] as? [[String: Any]] else {
            throw Failure(message: "macOS returned an unreadable external-drive list.")
        }
        var seen: Set<String> = []
        return try disks.compactMap { disk in
            guard let identifier = disk["DeviceIdentifier"] as? String, Self.isWholeDisk(identifier) else {
                throw Failure(message: "macOS returned an invalid external-drive identifier.")
            }
            // Only top-level whole disks are candidates; never individual partitions or APFS volumes.
            guard disk["OSInternal"] as? Bool != true, seen.insert(identifier).inserted else { return nil }
            let partitions = [disk] + (disk["Partitions"] as? [[String: Any]] ?? [])
            let volumes = partitions + partitions.flatMap { $0["APFSVolumes"] as? [[String: Any]] ?? [] }
            var names: [String] = []
            for volume in volumes {
                if volume["Content"] as? String != "EFI",
                   let name = volume["VolumeName"] as? String, !name.isEmpty, !names.contains(name) {
                    names.append(name)
                }
            }
            return Drive(identifier: identifier, name: names.isEmpty ? identifier : names.joined(separator: ", "))
        }
    }

    private func startupDisks() throws -> Set<String> {
        let info = try dictionary(["info", "-plist", "/"])
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]], !stores.isEmpty {
            let identifiers = try stores.map { store -> String in
                guard let identifier = store["APFSPhysicalStore"] as? String,
                      let whole = Self.wholeDisk(containing: identifier) else {
                    throw Failure(message: "Could not identify the startup drive. No drives were ejected.")
                }
                return whole
            }
            return Set(identifiers)
        }
        // Non-APFS startup volumes have a physical parent. An APFS container's parent alone
        // isn't enough to protect its physical stores, so fail safely if those are missing.
        guard info["APFSContainerReference"] == nil,
              info["VirtualOrPhysical"] as? String == "Physical",
              let identifier = (info["ParentWholeDisk"] ?? info["DeviceIdentifier"]) as? String,
              let whole = Self.wholeDisk(containing: identifier) else {
            throw Failure(message: "Could not identify the startup drive. No drives were ejected.")
        }
        return [whole]
    }

    private func dictionary(_ arguments: [String]) throws -> [String: Any] {
        let reply = try run(arguments)
        guard reply.status == 0 else {
            throw Failure(message: Self.detail(reply, fallback: "macOS could not read the drive information."))
        }
        guard let value = try? PropertyListSerialization.propertyList(from: Data(reply.output.utf8), format: nil),
              let dictionary = value as? [String: Any] else {
            throw Failure(message: "macOS returned unreadable drive information.")
        }
        return dictionary
    }

    private static func detail(_ reply: Subprocess.Result, fallback: String) -> String {
        let errors = reply.errors.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = reply.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return !errors.isEmpty ? errors : (!output.isEmpty ? output : fallback)
    }

    private static func isWholeDisk(_ identifier: String) -> Bool {
        identifier.range(of: #"^disk[0-9]+$"#, options: .regularExpression) != nil
    }

    private static func wholeDisk(containing identifier: String) -> String? {
        guard identifier.range(of: #"^disk[0-9]+(?:s[0-9]+)*$"#, options: .regularExpression) != nil,
              let range = identifier.range(of: #"^disk[0-9]+"#, options: .regularExpression) else { return nil }
        return String(identifier[range])
    }
}
