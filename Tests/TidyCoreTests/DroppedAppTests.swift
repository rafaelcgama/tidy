import XCTest
@testable import TidyCore

final class DroppedAppTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/rafael", isDirectory: true)

    private func verdict(_ path: String) -> DroppedApp.Verdict {
        DroppedApp.check(URL(fileURLWithPath: path), home: home)
    }

    private func accepted(_ path: String) -> DroppedApp.Verdict {
        .accepted(URL(fileURLWithPath: path, isDirectory: true))
    }

    func testAcceptsAppsWhereverTheyAre() {
        for path in ["/Applications/Foo.app", "/Applications/Utilities/Foo.app", "/Users/rafael/Applications/Foo.app",
                     "/Users/rafael/Desktop/Foo.app", "/Volumes/Backup/Foo.app"] {
            XCTAssertEqual(verdict(path), accepted(path), path)
        }
    }

    func testAcceptsPlugIns() {
        for path in ["/Library/PreferencePanes/MySQL.prefPane", "/Users/rafael/Library/Screen Savers/Aerial.saver",
                     "/Users/rafael/Desktop/Markdown.qlgenerator"] {
            XCTAssertEqual(verdict(path), accepted(path), path)
        }
        guard case .refused(let reason) = verdict("/Users/rafael/Downloads/Aerial.saver") else { return XCTFail("Downloads") }
        XCTAssertTrue(reason.contains("Downloads"))
        XCTAssertEqual(verdict("/Library/Audio/Plug-Ins/HAL/Foo.driver/Contents/PlugIns/Bar.plugin"),
                       .refused("That's part of another plug-in. Drag that one itself."))
    }

    func testNeverOpensAnAppInDownloads() {
        for path in ["/Users/rafael/Downloads/Foo.app", "/Users/rafael/downloads/Foo.app",
                     "/Users/rafael/Downloads/Zoom/Foo.app", "/Users/rafael/Desktop/../Downloads/Foo.app"] {
            guard case .refused(let reason) = verdict(path) else { return XCTFail("\(path) should be refused") }
            XCTAssertTrue(reason.contains("Downloads"), path)
        }
        XCTAssertEqual(verdict("/Users/rafael/Downloads2/Foo.app"), accepted("/Users/rafael/Downloads2/Foo.app"))
    }

    func testRefusesWhatCannotOrShouldNotBeRemoved() {
        XCTAssertEqual(verdict("/Applications/Foo.txt"), .refused("That isn't an app or a plug-in."))
        XCTAssertEqual(DroppedApp.check(URL(string: "https://example.com/Foo.app")!, home: home), .refused("That isn't an app or a plug-in."))
        XCTAssertEqual(verdict("/Users/rafael/.Trash/Foo.app"), .refused("That's already in the Trash."))
        XCTAssertEqual(verdict("/Volumes/Backup/.Trashes/501/Foo.app"), .refused("That's already in the Trash."))
        XCTAssertEqual(verdict("/System/Applications/Safari.app"), .refused("What comes with macOS can't be removed."))
        XCTAssertEqual(verdict("/System/Library/PreferencePanes/Displays.prefPane"), .refused("What comes with macOS can't be removed."))
        XCTAssertEqual(verdict("/Applications/Foo.app/Contents/Helpers/Bar.app"), .refused("That's part of another app. Drag the app itself."))
    }
}
