import XCTest
@testable import TidyCore

final class UninstallerExtrasTests: XCTestCase {
    var tmp: URL!
    var library: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = tmp.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func entry(_ relative: String) throws {
        let url = library.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent("data"))
    }

    private func bundle(_ url: URL, id: String, helpers: [String] = []) throws {
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        var plist: [String: Any] = ["CFBundleIdentifier": id]
        if !helpers.isEmpty { plist["SMPrivilegedExecutables"] = Dictionary(uniqueKeysWithValues: helpers.map { ($0, "x") }) }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
    }

    func testFindsTheContainersOfTheAppAndItsOwnExtensions() async throws {
        let app = tmp.appendingPathComponent("Applications/1Password.app")
        try bundle(app, id: "com.1password.1password", helpers: ["com.1password.helper"])
        try bundle(app.appendingPathComponent("Contents/PlugIns/Safari.appex"), id: "com.1password.safari")
        try bundle(app.appendingPathComponent("Contents/XPCServices/Downloader.xpc"), id: "org.sparkle-project.Downloader")
        try entry("Containers/com.1password.1password")
        try entry("Containers/com.1password.safari")
        try entry("Containers/org.sparkle-project.Downloader")
        try entry("Group Containers/2BUA8C4S2C.com.1password.safari")
        try entry("Group Containers/2BUA8C4S2C.com.1password")
        try entry("Application Support/1Password")
        try entry("PrivilegedHelperTools/com.1password.helper")

        let installed = try XCTUnwrap(InstalledApp(bundleURL: app))
        let scanner = UninstallScanner(app: installed, finder: LeftoverFinder(library: library), installedBundleIDs: [])
        let items = try await scanner.scan { _ in }
        let found = Set(items.map { "\($0.url.deletingLastPathComponent().lastPathComponent)/\($0.url.lastPathComponent)" })
        XCTAssertEqual(found, ["Applications/1Password.app", "Containers/com.1password.1password", "Containers/com.1password.safari",
                               "Group Containers/2BUA8C4S2C.com.1password.safari", "Application Support/1Password",
                               "PrivilegedHelperTools/com.1password.helper"],
                       "another maker's container and the maker-wide group stay")
    }

    func testAnExtensionContainerOfAnotherInstalledAppStays() throws {
        try entry("Containers/com.example.editor.share")
        let items = LeftoverFinder(library: library).leftovers(bundleID: "com.example.viewer", appName: "Viewer",
                                                               installedBundleIDs: ["com.example.editor.share"],
                                                               embeddedIDs: ["com.example.editor.share"])
        XCTAssertTrue(items.isEmpty)
    }

    func testReadsWhichAppsHomebrewInstalled() throws {
        let json = """
        {"formulae": [], "casks": [
          {"token": "zoom", "artifacts": [{"uninstall": [{"quit": "us.zoom.xos"}]}, {"app": ["zoom.us.app"], "target": "/Applications/zoom.us.app"}]},
          {"token": "visual-studio-code", "artifacts": [{"app": ["Visual Studio Code.app"]}, {"binary": ["code"]}]},
          {"token": "renamed", "artifacts": [{"app": ["Thing.app", {"target": "Other Thing.app"}]}]},
          {"token": "--evil", "artifacts": [{"app": ["Evil.app"]}]},
          {"token": "sneaky", "artifacts": [{"app": ["x.app"], "target": "/Applications/../x.app"}]}
        ]}
        """
        let casks = HomebrewCasks.parse(Data(json.utf8))
        XCTAssertEqual(casks.tokens, ["/Applications/zoom.us.app": "zoom",
                                      "/Applications/Visual Studio Code.app": "visual-studio-code",
                                      "/Applications/Other Thing.app": "renamed"])
        XCTAssertEqual(casks.token(for: URL(fileURLWithPath: "/Users/me/Applications/zoom.us.app")), "zoom")
        XCTAssertNil(casks.token(for: URL(fileURLWithPath: "/Applications/Safari.app")))
        XCTAssertEqual(HomebrewCasks.uninstallArguments("zoom"), ["uninstall", "--cask", "--force", "--", "zoom"])
        XCTAssertFalse(HomebrewCasks.isValidToken("Zoom; rm"))
        XCTAssertTrue(HomebrewCasks.isValidToken("font-fira-code@2"))
    }

    func testKnowsWhetherHomebrewStillHasTheCask() throws {
        let brew = tmp.appendingPathComponent("homebrew/bin/brew")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("homebrew/Caskroom/zoom"), withIntermediateDirectories: true)
        XCTAssertTrue(HomebrewCasks.isInstalled("zoom", brew: brew))
        XCTAssertFalse(HomebrewCasks.isInstalled("slack", brew: brew))
        XCTAssertFalse(HomebrewCasks.isInstalled("../zoom", brew: brew))
    }
}
