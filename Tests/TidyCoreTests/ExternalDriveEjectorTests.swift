import Foundation
import XCTest
@testable import TidyCore

/// All disk operations use recorded plist answers. These tests never unmount or eject a real disk.
final class ExternalDriveEjectorTests: XCTestCase {
    private let list = ["list", "-plist", "external", "physical"]
    private let root = ["info", "-plist", "/"]

    private struct Step {
        let arguments: [String]
        let answer: Swift.Result<Subprocess.Result, Error>

        init(_ arguments: [String], _ result: Subprocess.Result) {
            self.arguments = arguments
            self.answer = .success(result)
        }

        init(_ arguments: [String], error: Error) {
            self.arguments = arguments
            self.answer = .failure(error)
        }
    }

    private enum FixtureError: Error { case unexpectedCommand, launchFailed }

    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var steps: [Step]
        private(set) var calls: [[String]] = []

        init(_ steps: [Step]) { self.steps = steps }

        func run(_ arguments: [String]) throws -> Subprocess.Result {
            lock.lock()
            defer { lock.unlock() }
            calls.append(arguments)
            guard !steps.isEmpty else {
                XCTFail("Unexpected disk operation: \(arguments)")
                throw FixtureError.unexpectedCommand
            }
            let step = steps.removeFirst()
            guard arguments == step.arguments else {
                XCTFail("Expected \(step.arguments), got \(arguments)")
                throw FixtureError.unexpectedCommand
            }
            return try step.answer.get()
        }

        func assertFinished(file: StaticString = #filePath, line: UInt = #line) {
            lock.lock()
            defer { lock.unlock() }
            XCTAssertTrue(steps.isEmpty, "Expected commands were not run: \(steps.map(\.arguments))", file: file, line: line)
            XCTAssertFalse(calls.contains { $0.contains("force") }, "Never force an unmount", file: file, line: line)
        }
    }

    private func plist(_ object: [String: Any]) throws -> Subprocess.Result {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        return Subprocess.Result(status: 0, output: String(decoding: data, as: UTF8.self), errors: "")
    }

    private func inventory(_ disks: [[String: Any]]) throws -> Subprocess.Result {
        try plist(["AllDisksAndPartitions": disks])
    }

    private func disk(_ identifier: String, name: String = "Backup") -> [String: Any] {
        ["DeviceIdentifier": identifier, "Content": "GUID_partition_scheme", "Partitions": [
            ["DeviceIdentifier": identifier + "s1", "Content": "EFI", "VolumeName": "EFI"],
            ["DeviceIdentifier": identifier + "s2", "Content": "Apple_HFS", "VolumeName": name],
        ]]
    }

    private func startup(stores: [String] = ["disk0s2"]) throws -> Subprocess.Result {
        try plist([
            "DeviceIdentifier": "disk3s1s1", "ParentWholeDisk": "disk3", "MountPoint": "/",
            "APFSContainerReference": "disk3",
            "APFSPhysicalStores": stores.map { ["APFSPhysicalStore": $0] },
        ])
    }

    private func info(_ identifier: String, internalDrive: Bool = false,
                      whole: Bool = true, kind: String = "Physical", name: String = "USB Disk") throws -> Subprocess.Result {
        try plist([
            "DeviceIdentifier": identifier, "Internal": internalDrive, "WholeDisk": whole,
            "VirtualOrPhysical": kind, "MediaName": name,
        ])
    }

    private var ejected: Subprocess.Result { .init(status: 0, output: "Disk ejected", errors: "") }

    func testNoExternalDrivesDoesNotIssueAnyEjectCommand() throws {
        let script = Script([Step(list, try inventory([]))])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertTrue(result.ejected.isEmpty)
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertNil(result.verificationError)
        script.assertFinished()
    }

    func testSuccessfulEjectionIsSafeEvenWhenPhysicalDeviceRemainsListed() throws {
        let external = disk("disk4", name: "EXTERNAL")
        let script = Script([
            Step(list, try inventory([external])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4")),
            Step(["eject", "/dev/disk4"], ejected),
            Step(list, try inventory([external])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk4"])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertTrue(result.safeToUnplug)
        script.assertFinished()
    }

    func testWholeAPFSDriveWithSeveralVolumesIsEjectedOnceWithoutForce() throws {
        let apfs: [String: Any] = [
            "DeviceIdentifier": "disk4", "Content": "GUID_partition_scheme", "Partitions": [
                ["DeviceIdentifier": "disk4s1", "Content": "EFI", "VolumeName": "EFI"],
                ["DeviceIdentifier": "disk4s2", "Content": "Apple_APFS",
                 "APFSVolumes": [
                    ["DeviceIdentifier": "disk5s1", "VolumeName": "Photos"],
                    ["DeviceIdentifier": "disk5s2", "VolumeName": "Archive"],
                 ]],
            ],
        ]
        let script = Script([
            Step(list, try inventory([apfs])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4")),
            Step(["eject", "/dev/disk4"], ejected), Step(list, try inventory([])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk4"])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(result.safeToUnplug)
        XCTAssertEqual(script.calls.filter { $0.first == "eject" }, [["eject", "/dev/disk4"]])
        script.assertFinished()
    }

    func testUnnamedDriveUsesItsValidatedMediaName() throws {
        let script = Script([
            Step(list, try inventory([["DeviceIdentifier": "disk4", "Content": "GUID_partition_scheme"]])),
            Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4", name: "Portable SSD")),
            Step(["eject", "/dev/disk4"], ejected), Step(list, try inventory([])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.first?.name, "Portable SSD")
        XCTAssertTrue(result.safeToUnplug)
        script.assertFinished()
    }

    func testExternalStartupPhysicalStoresAreNeverEjected() throws {
        let boot = disk("disk4", name: "External macOS")
        let backup = disk("disk6", name: "Backup")
        let script = Script([
            Step(list, try inventory([boot, backup])), Step(root, try startup(stores: ["disk4s2", "disk7s2"])),
            Step(["info", "-plist", "/dev/disk6"], try info("disk6")),
            Step(["eject", "/dev/disk6"], ejected), Step(list, try inventory([boot])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk6"])
        XCTAssertFalse(result.safeToUnplug)
        XCTAssertFalse(script.calls.contains { $0 == ["eject", "/dev/disk4"] })
        script.assertFinished()
    }

    func testNonAPFSStartupWholeDiskIsNeverEjected() throws {
        let boot = disk("disk4", name: "External startup")
        let script = Script([
            Step(list, try inventory([boot])),
            Step(root, try plist(["DeviceIdentifier": "disk4s2", "ParentWholeDisk": "disk4", "MountPoint": "/", "VirtualOrPhysical": "Physical"])),
            Step(list, try inventory([boot])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertTrue(result.ejected.isEmpty)
        XCTAssertFalse(result.safeToUnplug)
        XCTAssertFalse(script.calls.contains { $0.first == "eject" })
        script.assertFinished()
    }

    func testBusyDriveDoesNotPreventAnotherDriveFromBeingEjected() throws {
        let busy = disk("disk4", name: "Work")
        let backup = disk("disk6", name: "Backup")
        let script = Script([
            Step(list, try inventory([busy, backup])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4")),
            Step(["eject", "/dev/disk4"], .init(status: 1, output: "", errors: "Volume Work is busy: in use by an application.")),
            Step(["info", "-plist", "/dev/disk6"], try info("disk6")),
            Step(["eject", "/dev/disk6"], ejected), Step(list, try inventory([busy, backup])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk6"])
        XCTAssertEqual(result.failed.map(\.drive.identifier), ["disk4"])
        XCTAssertEqual(result.failed.first?.drive.name, "Work")
        XCTAssertTrue(result.failed.first?.reason.contains("busy") == true)
        XCTAssertEqual(result.remaining.map(\.identifier), ["disk4"])
        XCTAssertFalse(result.safeToUnplug)
        script.assertFinished()
    }

    func testFailedOrMalformedInventoryNeverLooksLikeNoDrives() throws {
        let responses: [Subprocess.Result] = [
            .init(status: 1, output: "", errors: "DiskManagement unavailable"),
            .init(status: 0, output: "not a property list", errors: ""),
            try plist([:]),
            try inventory([["DeviceIdentifier": "disk4s2"]]),
            try inventory([["DeviceIdentifier": "disk4; touch /tmp/unsafe"]]),
        ]
        for response in responses {
            let script = Script([Step(list, response)])
            XCTAssertThrowsError(try ExternalDriveEjector(run: { try script.run($0) }).ejectAll())
            XCTAssertFalse(script.calls.contains { $0.first == "eject" })
            script.assertFinished()
        }
    }

    func testDiscoveryLaunchFailureIsReportedBeforeAnyEjection() {
        let script = Script([Step(list, error: FixtureError.launchFailed)])
        XCTAssertThrowsError(try ExternalDriveEjector(run: { try script.run($0) }).ejectAll())
        script.assertFinished()
    }

    func testMalformedStartupInformationBlocksAllEjections() throws {
        let startupAnswers: [Subprocess.Result] = [
            .init(status: 1, output: "", errors: "Cannot inspect startup volume"),
            try plist([:]),
            try plist(["APFSContainerReference": "disk3", "ParentWholeDisk": "disk3"]),
            try plist(["DeviceIdentifier": "disk3", "ParentWholeDisk": "disk3", "VirtualOrPhysical": "Virtual", "CoreStorageLVUUID": "virtual-startup"]),
        ]
        for answer in startupAnswers {
            let script = Script([Step(list, try inventory([disk("disk4")])), Step(root, answer)])
            XCTAssertThrowsError(try ExternalDriveEjector(run: { try script.run($0) }).ejectAll())
            XCTAssertFalse(script.calls.contains { $0.first == "eject" })
            script.assertFinished()
        }
    }

    func testRevalidationRejectsInternalVirtualAndNonWholeDevices() throws {
        let unsafe: [Subprocess.Result] = [
            try info("disk4", internalDrive: true),
            try info("disk4", whole: false),
            try info("disk4", kind: "Virtual"),
            try info("disk9"),
            try plist(["DeviceIdentifier": "disk4"]),
        ]
        for answer in unsafe {
            let candidate = disk("disk4")
            let script = Script([
                Step(list, try inventory([candidate])), Step(root, try startup()),
                Step(["info", "-plist", "/dev/disk4"], answer), Step(list, try inventory([candidate])),
            ])
            let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
            XCTAssertTrue(result.ejected.isEmpty)
            XCTAssertEqual(result.failed.map(\.drive.identifier), ["disk4"])
            XCTAssertFalse(result.safeToUnplug)
            XCTAssertFalse(script.calls.contains { $0.first == "eject" })
            script.assertFinished()
        }
    }

    func testARevalidationLaunchFailureDoesNotStopOtherDrives() throws {
        let first = disk("disk4", name: "Gone")
        let second = disk("disk6", name: "Backup")
        let script = Script([
            Step(list, try inventory([first, second])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], error: FixtureError.launchFailed),
            Step(["info", "-plist", "/dev/disk6"], try info("disk6")),
            Step(["eject", "/dev/disk6"], ejected), Step(list, try inventory([])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk6"])
        XCTAssertEqual(result.failed.map(\.drive.identifier), ["disk4"])
        XCTAssertFalse(result.safeToUnplug)
        script.assertFinished()
    }

    func testNewlyConnectedDrivePreventsSafeToUnplugMessage() throws {
        let script = Script([
            Step(list, try inventory([disk("disk4")])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4")),
            Step(["eject", "/dev/disk4"], ejected),
            Step(list, try inventory([disk("disk4"), disk("disk6", name: "New drive")])),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk4"])
        XCTAssertEqual(result.remaining.map(\.identifier), ["disk6"])
        XCTAssertFalse(result.safeToUnplug)
        script.assertFinished()
    }

    func testFinalInventoryFailurePreventsSafeToUnplugMessage() throws {
        let script = Script([
            Step(list, try inventory([disk("disk4")])), Step(root, try startup()),
            Step(["info", "-plist", "/dev/disk4"], try info("disk4")),
            Step(["eject", "/dev/disk4"], ejected),
            Step(list, .init(status: 1, output: "", errors: "Disk service stopped responding")),
        ])
        let result = try ExternalDriveEjector(run: { try script.run($0) }).ejectAll()
        XCTAssertEqual(result.ejected.map(\.identifier), ["disk4"])
        XCTAssertNotNil(result.verificationError)
        XCTAssertFalse(result.safeToUnplug)
        script.assertFinished()
    }
}
