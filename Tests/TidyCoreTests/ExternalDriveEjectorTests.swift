import Foundation
import XCTest
@testable import TidyCore

/// Fixtures have no access to Disk Arbitration, USB devices or real volumes.
final class ExternalDriveEjectorTests: XCTestCase {
    typealias Ejector = ExternalDriveEjector
    typealias Drive = Ejector.Drive
    let drive = Drive(target: .disk(bsd: "disk4", registryID: 40, image: false), name: "Backup")
    let image = Drive(target: .disk(bsd: "disk5", registryID: 50, image: true), name: "Installer")
    let share = Drive(target: .volume(path: "/Volumes/Work", id: 22), name: "Work")

    private final class Devices: @unchecked Sendable {
        var mounted: [Drive]
        var startup: Set<String> = ["disk0"]
        var calls: [Drive] = []
        var bootChecks = 0
        var snapshots = 0
        var badBoot = false
        var failSnapshot: Int?
        var beforeSnapshot: ((Devices) -> Void)?
        var busy: Drive?
        var stayMounted = false

        init(_ devices: [Drive]) { mounted = devices }
        func run() throws -> Ejector.Result {
            try Ejector(inventory: {
                self.snapshots += 1
                if self.snapshots == self.failSnapshot { throw Ejector.Failure("Mount service unavailable.") }
                self.beforeSnapshot?(self)
                return self.mounted
            }, startup: {
                self.bootChecks += 1
                if self.badBoot { throw Ejector.Failure("Unknown startup disk.") }
                return self.startup
            }, eject: { target in
                self.calls.append(target)
                if target == self.busy { throw Ejector.Failure("Busy.") }
                if !self.stayMounted { self.mounted.removeAll { $0 == target } }
            }).ejectAll()
        }
    }

    func testNoDevicesDoesNoWork() throws {
        let devices = Devices([])
        let result = try devices.run()
        XCTAssertTrue(devices.calls.isEmpty)
        XCTAssertEqual(devices.bootChecks, 0)
        XCTAssertFalse(result.safeToUnplug)
    }

    func testEachConfirmedEjectionNamesOnlyThatTarget() throws {
        let devices = Devices([share, image, drive])
        let result = try devices.run()
        XCTAssertEqual(devices.calls, [share, image, drive])
        XCTAssertEqual(result.ejected, devices.calls)
        XCTAssertEqual(result.feedback, "Ejected Work, Installer, Backup.")
        XCTAssertTrue(result.safeToUnplug)
    }

    func testOnlyMountedStorageAppearsInTheResult() throws {
        let devices = Devices([drive])
        let result = try devices.run()
        XCTAssertEqual(result.feedback, "Ejected Backup.")
        XCTAssertFalse(result.feedback.contains("Safe to unplug"))
    }

    func testBusyVolumeDoesNotBlockOtherDevices() throws {
        let devices = Devices([share, drive])
        devices.busy = share
        let result = try devices.run()
        XCTAssertEqual(result.ejected, [drive])
        XCTAssertEqual(result.failed.map(\.drive), [share])
        XCTAssertEqual(result.remaining, [share])
        XCTAssertFalse(result.safeToUnplug)
    }

    func testEmptyInitialInventoryStillVerifiesNewlyConnectedDevice() throws {
        let devices = Devices([])
        let new = share
        devices.beforeSnapshot = { if $0.snapshots == 2 { $0.mounted = [new] } }
        XCTAssertEqual(try devices.run().remaining, [share])
    }

    func testReusedBSDNumberNeverTargetsNewDrive() throws {
        let devices = Devices([drive])
        let replacement = Drive(target: .disk(bsd: "disk4", registryID: 41, image: false), name: "New")
        devices.beforeSnapshot = { if $0.snapshots == 2 { $0.mounted = [replacement] } }
        let result = try devices.run()
        XCTAssertTrue(devices.calls.isEmpty)
        XCTAssertEqual(result.remaining, [replacement])
    }

    func testReusedMountPointNeverTargetsNewShare() throws {
        let devices = Devices([share])
        let replacement = Drive(target: .volume(path: "/Volumes/Work", id: 23), name: "Work")
        devices.beforeSnapshot = { if $0.snapshots == 2 { $0.mounted = [replacement] } }
        XCTAssertEqual(try devices.run().remaining, [replacement])
        XCTAssertTrue(devices.calls.isEmpty)
    }

    func testBusyOrRemountedDeviceNeverAppearsAsEjected() throws {
        let devices = Devices([drive])
        devices.stayMounted = true
        let result = try devices.run()
        XCTAssertEqual(result.remaining, [drive])
        XCTAssertTrue(result.ejected.isEmpty)
        XCTAssertFalse(result.safeToUnplug)
    }

    func testInventoryFailuresAreVisible() throws {
        let devices = Devices([drive])
        devices.failSnapshot = 1
        XCTAssertThrowsError(try devices.run())
        let after = Devices([drive])
        after.failSnapshot = 3
        let result = try after.run()
        XCTAssertNotNil(result.verificationError)
        XCTAssertTrue(result.ejected.isEmpty)
        XCTAssertFalse(result.safeToUnplug)
    }

    func testExternalStartupDriveIsProtected() throws {
        let devices = Devices([drive, share])
        devices.startup = ["disk4", "disk6"]
        let result = try devices.run()
        XCTAssertEqual(devices.calls, [share])
        XCTAssertEqual(result.failed.map(\.drive), [drive])
    }

    func testUnresolvedStartupOrUnknownVolumeIsNeverEjected() throws {
        let unknown = Drive(target: .unknown(path: "/Volumes/Other"), name: "Other")
        let devices = Devices([drive, unknown, share])
        devices.badBoot = true
        XCTAssertEqual(try devices.run().failed.map(\.drive), [drive, unknown])
        XCTAssertEqual(devices.calls, [share])
    }

    func testAPFSFusionAndNonAPFSStartupStores() throws {
        func disks(_ plist: [String: Any]) throws -> Set<String> {
            try Ejector.startupDisks(PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0))
        }
        XCTAssertEqual(try disks(["APFSPhysicalStores": [["APFSPhysicalStore": "disk2s1"], ["APFSPhysicalStore": "disk4s2"]]]), ["disk2", "disk4"])
        XCTAssertEqual(try disks(["VirtualOrPhysical": "Physical", "DeviceIdentifier": "disk4s2"]), ["disk4"])
        XCTAssertThrowsError(try disks(["APFSContainerReference": "disk2", "ParentWholeDisk": "disk2"]))
        XCTAssertThrowsError(try disks(["APFSPhysicalStores": [["APFSPhysicalStore": "disk4s2"], [:]]]))
        XCTAssertThrowsError(try disks(["VirtualOrPhysical": "Physical", "DeviceIdentifier": "disk2-other"]))
    }

    func testSystemAndAutomountFilesystemsStayOutOfUserVolumeRequests() {
        XCTAssertTrue(MountedDevices.isUserMount(path: "/Volumes/NAS", kind: "smbfs", flags: 0))
        XCTAssertTrue(MountedDevices.isUserMount(path: "/Volumes/Installer", kind: "hfs", flags: UInt32(MNT_LOCAL)))
        XCTAssertFalse(MountedDevices.isUserMount(path: "/", kind: "apfs", flags: UInt32(MNT_ROOTFS)))
        XCTAssertFalse(MountedDevices.isUserMount(path: "/System/Volumes/VM", kind: "apfs", flags: 0))
        XCTAssertFalse(MountedDevices.isUserMount(path: "/Volumes/Hidden", kind: "apfs", flags: UInt32(MNT_DONTBROWSE)))
        XCTAssertFalse(MountedDevices.isUserMount(path: "/home", kind: "autofs", flags: 0))
    }
}
