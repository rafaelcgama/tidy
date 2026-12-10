import Darwin
import DiskArbitration
import Foundation
import IOKit

/// Discovery reads the kernel mount table and device registry. It never lists files on a volume.
enum MountedDevices {
    typealias Drive = ExternalDriveEjector.Drive
    typealias Target = ExternalDriveEjector.Target
    typealias Failure = ExternalDriveEjector.Failure

    static func inventory() throws -> [Drive] {
        guard let session = DASessionCreate(nil) else { throw Failure("Disk Arbitration is unavailable.") }
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { throw Failure("Couldn’t check mounted volumes.") }
        defer { free(buffer) }
        var names: [Target: [String]] = [:]
        var members: [Target: [ExternalDriveEjector.MountedVolume]] = [:]
        for var mount in UnsafeBufferPointer(start: buffer, count: Int(count)) {
            let path = withUnsafeBytes(of: &mount.f_mntonname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let source = withUnsafeBytes(of: &mount.f_mntfromname) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let kind = withUnsafeBytes(of: &mount.f_fstypename) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            let userMount = isUserMount(path: path, kind: kind, flags: mount.f_flags)
            let fsid = mount.f_fsid.val
            let id = UInt64(UInt32(bitPattern: fsid.0)) << 32 | UInt64(UInt32(bitPattern: fsid.1))
            let target: Target
            if source.range(of: #"^/dev/disk[0-9]+(?:s[0-9]+)*\z"#, options: .regularExpression) != nil {
                switch try media(source: source, session: session) {
                case .internalDisk: continue
                case .image(let bsd, let id):
                    guard userMount else { continue }
                    target = .disk(bsd: bsd, registryID: id, image: true)
                case .external(let bsd, let id): target = .disk(bsd: bsd, registryID: id, image: false)
                case .unidentified:
                    guard userMount else { continue }
                    target = .unknown(path: path)
                }
                members[target, default: []].append(.init(bsd: source, fsid: id))
            } else {
                guard userMount else { continue }
                target = .volume(path: path, id: id)
            }
            let name = path == "/" ? "Startup drive" : (path as NSString).lastPathComponent
            names[target, default: []].append(name)
        }
        // Images and shares can themselves be backed by an external disk. Handle them before their host.
        return names.map { Drive(target: $0.key, name: $0.value.sorted().joined(separator: ", "), volumes: members[$0.key] ?? []) }
            .sorted { ($0.target.order, $0.name) < ($1.target.order, $1.name) }
    }

    static func isUserMount(path: String, kind: String, flags: UInt32) -> Bool {
        guard flags & UInt32(MNT_DONTBROWSE | MNT_ROOTFS) == 0, path != "/", kind != "autofs",
              !["/System", "/private", "/dev", "/Library", "/usr", "/bin", "/sbin"].contains(where: {
                  path == $0 || path.hasPrefix($0 + "/")
              }) else { return false }
        return path.hasPrefix("/Volumes/") || path.hasPrefix("/Users/") || flags & UInt32(MNT_LOCAL) == 0
    }

    enum Media {
        case internalDisk, unidentified
        case image(String, UInt64), external(String, UInt64)
    }

    /// Walk past synthesized APFS containers to the outer whole medium. Never infer physical identity
    /// by truncating an APFS volume number.
    static func media(source: String, session: DASession) throws -> Media {
        guard let disk = DADiskCreateFromBSDName(nil, session, source) else { return .unidentified }
        var node = DADiskCopyIOMedia(disk)
        var whole: io_registry_entry_t = 0
        defer { if whole != 0 { IOObjectRelease(whole) } }
        while node != 0 {
            if IOObjectConformsTo(node, "IOMedia") != 0, property(node, "Whole") as? Bool == true {
                if whole != 0 { IOObjectRelease(whole) }
                IOObjectRetain(node)
                whole = node
            }
            var parent: io_registry_entry_t = 0
            IORegistryEntryGetParentEntry(node, kIOServicePlane, &parent)
            IOObjectRelease(node)
            node = parent
        }
        guard whole != 0, let bsd = property(whole, "BSD Name") as? String,
              let drive = DADiskCreateFromIOMedia(nil, session, whole),
              let desc = DADiskCopyDescription(drive) as? [String: Any],
              desc[kDADiskDescriptionMediaWholeKey as String] as? Bool == true else { return .unidentified }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(whole, &id) == KERN_SUCCESS else { return .unidentified }
        let characteristics = IORegistryEntrySearchCFProperty(whole, kIOServicePlane, "Protocol Characteristics" as CFString, nil,
            IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)) as? [String: Any]
        let location = characteristics?["Physical Interconnect Location"] as? String
        let bus = desc[kDADiskDescriptionDeviceProtocolKey as String] as? String
        if location == "File" || bus == "Disk Image" { return .image(bsd, id) }
        if desc[kDADiskDescriptionMediaRemovableKey as String] as? Bool == true,
           bus == "Secure Digital" || bus == "ATAPI" || desc[kDADiskDescriptionMediaEjectableKey as String] as? Bool == true {
            return .external(bsd, id)
        }
        if desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool == true { return .internalDisk }
        guard let bus, bus != "Virtual Interface", desc[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false
        else { return .unidentified }
        return .external(bsd, id)
    }

    private static func property(_ node: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(node, key as CFString, nil, 0)?.takeRetainedValue()
    }

    static func eject(_ drive: Drive) throws {
        guard let session = DASessionCreate(nil) else { throw Failure("Disk Arbitration is unavailable.") }
        guard let loop = CFRunLoopGetCurrent() else { throw Failure("Couldn’t start ejection.") }
        DASessionScheduleWithRunLoop(session, loop, CFRunLoopMode.defaultMode.rawValue)
        defer { DASessionUnscheduleFromRunLoop(session, loop, CFRunLoopMode.defaultMode.rawValue) }
        switch drive.target {
        case .disk(let bsd, let id, let image):
            func currentDisk() throws -> DADisk {
                let current = try media(source: bsd, session: session)
                switch current {
                case .external(bsd, id) where !image, .image(bsd, id) where image: break
                default: throw Failure("The device changed. Try Eject All again.")
                }
                guard let disk = DADiskCreateFromBSDName(nil, session, bsd) else { throw Failure("The drive disconnected.") }
                return disk
            }
            // APFS volumes belong to a synthesized disk. Unmount each actual mounted filesystem
            // before requesting ejection of its physical backing disk. A busy member vetoes ejection.
            for volume in drive.volumes {
                _ = try currentDisk()
                guard let current = try inventory().first(where: { $0.target == drive.target }),
                      current.volumes.contains(volume) else { continue }
                guard let leaf = DADiskCreateFromBSDName(nil, session, volume.bsd) else {
                    throw Failure("A volume changed. Try Eject All again.")
                }
                try request { DADiskUnmount(leaf, DADiskUnmountOptions(kDADiskUnmountOptionDefault), $0, $1) }
            }
            guard try !inventory().contains(where: { $0.target == drive.target }) else {
                throw Failure("A volume is still mounted. Close anything using it and try again.")
            }
            let unmounted = try currentDisk()
            try request { DADiskEject(unmounted, DADiskEjectOptions(kDADiskEjectOptionDefault), $0, $1) }
        case .volume(let path, _):
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
                  try inventory().contains(where: { $0.target == drive.target }) else {
                throw Failure("This mount changed. Try Eject All again.")
            }
            try request { DADiskUnmount(disk, DADiskUnmountOptions(kDADiskUnmountOptionDefault), $0, $1) }
        case .unknown: throw Failure("Eject it in Finder.")
        }
    }

    private final class Answer {
        var finished = false
        var error: String?
    }

    /// Synchronous on the worker's private run loop. No force option or escalation. Unscheduling the
    /// session on this same thread on exit prevents callbacks from accessing an expired context.
    private static func request(_ start: (DADiskUnmountCallback, UnsafeMutableRawPointer) -> Void) throws {
        let answer = Answer()
        start({ _, dissenter, pointer in
            guard let pointer else { return }
            let answer = Unmanaged<Answer>.fromOpaque(pointer).takeUnretainedValue()
            if let dissenter {
                answer.error = DADissenterGetStatusString(dissenter) as String? ?? "macOS declined the request. Close anything using it and try again."
            }
            answer.finished = true
        }, Unmanaged.passUnretained(answer).toOpaque())
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        while !answer.finished && ProcessInfo.processInfo.systemUptime < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.2, true)
        }
        guard answer.finished else { throw Failure("macOS hasn’t confirmed ejection. Check Finder before unplugging.") }
        if let error = answer.error { throw Failure(error) }
    }
}

private extension ExternalDriveEjector.Target {
    var order: Int {
        switch self {
        case .volume: return 0
        case .disk(_, _, let image): return image ? 1 : 2
        case .unknown: return 3
        }
    }
}
