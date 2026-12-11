import XCTest
@testable import TidyCore

/// The Uninstaller's Plugins and Widgets lists, and removing a plug-in with what its installer put on the Mac.
final class PluginRemovalTests: XCTestCase {
    /// Stands in for the startup disk.
    var disk: URL!

    override func setUpWithError() throws {
        disk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: disk, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: disk)
    }

    @discardableResult
    private func file(_ relative: String, bytes: Int = 10) throws -> URL {
        let url = disk.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    /// A bundle whose Info.plist (in `plistPlace`) gives this id and version.
    @discardableResult
    private func bundle(_ relative: String, id: String, version: String = "1.0", plistPlace: String = "Contents/Info.plist") throws -> URL {
        let url = disk.appendingPathComponent(relative)
        let plist = url.appendingPathComponent(plistPlace)
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version],
                                                      format: .xml, options: 0)
        try data.write(to: plist)
        return url
    }

    func testListsPlugInsAndWidgetsFromBothLibrariesButNotApples() throws {
        let user = disk.appendingPathComponent("Users/rafael/Library"), shared = disk.appendingPathComponent("Library")
        try bundle("Library/PreferencePanes/MySQL.prefPane", id: "com.oracle.oss.mysql.prefPane", version: "8.4.3")
        try bundle("Library/PreferencePanes/Network Link Conditioner.prefPane", id: "com.apple.Network-Link-Conditioner")
        try bundle("Library/PreferencePanes/.Hidden.prefPane", id: "com.example.hidden")
        try file("Library/PreferencePanes/notes.txt")
        try bundle("Users/rafael/Library/Screen Savers/Aerial.saver", id: "com.johncoates.Aerial", version: "3.6")
        try bundle("Users/rafael/Library/Widgets/Weather.wdgt", id: "com.example.widget.weather", plistPlace: "Info.plist")
        let libraries = [user, shared]

        let panes = PluginInventory.items(of: PluginInventory.plugins[0], libraries: libraries)
        XCTAssertEqual(panes.map(\.name), ["MySQL"])
        XCTAssertEqual(panes.first?.bundleID, "com.oracle.oss.mysql.prefPane")
        XCTAssertEqual(panes.first?.version, "8.4.3")
        XCTAssertEqual(panes.first?.isApp, false)

        let savers = PluginInventory.items(of: PluginInventory.plugins[1], libraries: libraries)
        XCTAssertEqual(savers.map(\.name), ["Aerial"])

        let widgets = PluginInventory.items(of: PluginInventory.widgets, libraries: libraries)
        XCTAssertEqual(widgets.map(\.bundleID), ["com.example.widget.weather"])

        XCTAssertTrue(PluginInventory.folders(libraries: libraries).contains(shared.appendingPathComponent("PreferencePanes")))
        XCTAssertNil(InstalledApp(pluginURL: disk.appendingPathComponent("Applications/Foo.app")))
        XCTAssertNil(InstalledApp(pluginURL: disk.appendingPathComponent("Library/PreferencePanes/notes.txt")))
    }

    func testHelperMayMoveProgramFoldersInUsrLocalButNotTheSharedOnes() {
        let policy = HelperPolicy.standard
        XCTAssertTrue(policy.accepts(URL(fileURLWithPath: "/usr/local/mysql-8.4.3-macos15-arm64")))
        XCTAssertTrue(policy.accepts(URL(fileURLWithPath: "/usr/local/mysql")))
        for name in ["bin", "lib", "include", "share", "etc", "var", "opt", "Cellar", "Caskroom", "Homebrew", "Frameworks", ".hidden"] {
            XCTAssertFalse(policy.accepts(URL(fileURLWithPath: "/usr/local/" + name)), name)
        }
        XCTAssertTrue(policy.accepts(URL(fileURLWithPath: "/usr/local/bin/mysqlsh")))
        XCTAssertTrue(policy.accepts(URL(fileURLWithPath: "/Library/Screen Savers/Aerial.saver")))
        XCTAssertFalse(policy.accepts(URL(fileURLWithPath: "/Library/Screen Savers/notes.txt")))
        XCTAssertTrue(policy.accepts(URL(fileURLWithPath: "/Library/Widgets/Weather.wdgt")))
    }

    // MARK: - Installer packages

    /// The helper's folders, moved onto the fake disk.
    private var folders: [HelperPolicy.Folder] {
        HelperPolicy.systemFolders.map {
            HelperPolicy.Folder(disk.path + $0.path.replacingOccurrences(of: "/private/var", with: "/var"),
                                suffixes: $0.suffixes, refusedPrefixes: $0.refusedPrefixes, refusedNames: $0.refusedNames)
        }
    }

    /// pkgutil for these packages: when each was installed, and what it installed, relative to the disk.
    private func packages(_ installed: [String: (time: Int, paths: [String])]) -> InstallerPackages {
        let root = disk.path
        return InstallerPackages(pkgutil: { arguments in
            switch arguments.first {
            case "--pkgs":
                return installed.keys.sorted().joined(separator: "\n") + "\n"
            case "--file-info":
                let path = arguments[1]
                let relative = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
                var output = "volume: /\npath: \(path)\n"
                for id in installed.keys.sorted() where installed[id]!.paths.contains(relative) {
                    output += "\npkgid: \(id)\npkg-version: 1.0\n"
                }
                return output
            case "--pkg-info":
                guard let package = installed[arguments[1]] else { return nil }
                return "package-id: \(arguments[1])\nversion: 1.0\nvolume: \(root)\nlocation: \ninstall-time: \(package.time)\n"
            case "--files":
                return installed[arguments[1]]?.paths.joined(separator: "\n")
            default:
                return nil
            }
        }, receiptsFolder: disk.appendingPathComponent("var/db/receipts"), folders: folders)
    }

    /// What the MySQL installer puts on a Mac: the server, its startup item and its settings pane, as three packages.
    private func installMySQL(extra: [String: (time: Int, paths: [String])] = [:]) throws -> (InstallerPackages, URL) {
        let pane = try bundle("Library/PreferencePanes/MySQL.prefPane", id: "com.oracle.oss.mysql.prefPane")
        try file("usr/local/mysql-8.4.3/bin/mysqld", bytes: 100)
        try FileManager.default.createSymbolicLink(atPath: disk.appendingPathComponent("usr/local/mysql").path, withDestinationPath: "mysql-8.4.3")
        try file("Library/LaunchDaemons/com.oracle.oss.mysql.mysqld.plist")
        try file("usr/local/mysql-shell/bin/mysqlsh")
        try file("Library/LaunchDaemons/com.other.helper.plist")
        for id in ["com.mysql.prefpane", "com.mysql.mysql", "com.mysql.launchd", "com.mysql.shell", "com.other.helper"] {
            try file("var/db/receipts/\(id).plist")
        }
        var installed: [String: (time: Int, paths: [String])] = [
            "com.mysql.prefpane": (1_700_000_000, ["Library", "Library/PreferencePanes", "Library/PreferencePanes/MySQL.prefPane",
                                                    "Library/PreferencePanes/MySQL.prefPane/Contents/Info.plist"]),
            "com.mysql.mysql": (1_700_000_030, ["usr", "usr/local", "usr/local/mysql-8.4.3", "usr/local/mysql-8.4.3/bin",
                                                "usr/local/mysql-8.4.3/bin/mysqld"]),
            "com.mysql.launchd": (1_700_000_031, ["Library/LaunchDaemons/com.oracle.oss.mysql.mysqld.plist"]),
            // Installed later, on its own: not part of this installer.
            "com.mysql.shell": (1_700_090_000, ["usr/local/mysql-shell", "usr/local/mysql-shell/bin/mysqlsh"]),
            // Same time, another maker.
            "com.other.helper": (1_700_000_010, ["Library/LaunchDaemons/com.other.helper.plist"]),
        ]
        installed.merge(extra) { _, new in new }
        return (packages(installed), pane)
    }

    /// Each item by its path below the fake disk. macOS may report the temporary folder as /var/... or as
    /// /private/var/...; only that prefix is evened out, so a symlink item keeps its own name.
    private func relative(_ items: [ScanItem]) -> [String: ScanItem] {
        let base = disk.path.hasPrefix("/private/") ? String(disk.path.dropFirst("/private".count)) : disk.path
        let roots = [base, "/private" + base]
        return Dictionary(uniqueKeysWithValues: items.map { item in
            let path = item.url.path
            let root = roots.first { path.hasPrefix($0 + "/") } ?? base
            return (String(path.dropFirst(root.count + 1)), item)
        })
    }

    func testPlugInTakesWhatItsInstallerPutOnTheMac() throws {
        let (packages, pane) = try installMySQL()
        let found = relative(packages.leftovers(of: pane, companions: true))
        XCTAssertEqual(Set(found.keys), ["usr/local/mysql-8.4.3", "usr/local/mysql", "Library/LaunchDaemons/com.oracle.oss.mysql.mysqld.plist",
                                         "var/db/receipts/com.mysql.prefpane.plist", "var/db/receipts/com.mysql.mysql.plist",
                                         "var/db/receipts/com.mysql.launchd.plist"])
        XCTAssertTrue(found.values.allSatisfy(\.isSelected))

        // Without its companions, only the pane's own package counts.
        XCTAssertEqual(Set(relative(packages.leftovers(of: pane)).keys), ["var/db/receipts/com.mysql.prefpane.plist"])
    }

    func testInstallerThatPutAnAppOnTheMacBelongsToTheApp() throws {
        try bundle("Applications/MySQL Helper.app", id: "com.mysql.helper")
        let (packages, pane) = try installMySQL(extra: ["com.mysql.helperapp": (1_700_000_020, ["Applications/MySQL Helper.app",
                                                                                                 "Applications/MySQL Helper.app/Contents/Info.plist"])])
        XCTAssertEqual(Set(relative(packages.leftovers(of: pane, companions: true)).keys), ["var/db/receipts/com.mysql.prefpane.plist"])
    }

    func testPlugInIsFoundByIDNotByName() async throws {
        let library = disk.appendingPathComponent("Library")
        let pane = try bundle("Library/PreferencePanes/MySQL.prefPane", id: "com.oracle.oss.mysql.prefPane")
        try file("Library/Preferences/com.oracle.oss.mysql.prefPane.plist")
        try file("Library/Application Support/MySQL/Workbench/connections.xml")
        let item = try XCTUnwrap(InstalledApp(pluginURL: pane))
        let found = try await UninstallScanner(app: item, finder: LeftoverFinder(library: library), installedBundleIDs: []).scan { _ in }
        func has(_ end: String) -> Bool { found.contains { $0.url.path.hasSuffix("/" + end) } }
        XCTAssertEqual(found.first { $0.url.path.hasSuffix("/MySQL.prefPane") }?.category, "Plug-in")
        XCTAssertTrue(has("Library/Preferences/com.oracle.oss.mysql.prefPane.plist"))
        XCTAssertFalse(has("Library/Application Support/MySQL"))
    }

    func testScannerTakesAnInstallersOtherPackagesOnlyForPlugIns() async throws {
        let library = disk.appendingPathComponent("Library")
        let (mysql, pane) = try installMySQL()
        let plugIn = try XCTUnwrap(InstalledApp(pluginURL: pane))
        let found = relative(try await UninstallScanner(app: plugIn, finder: LeftoverFinder(library: library), packages: mysql,
                                                        installedBundleIDs: []).scan { _ in })
        XCTAssertNotNil(found["usr/local/mysql-8.4.3"])
        XCTAssertNotNil(found["Library/LaunchDaemons/com.oracle.oss.mysql.mysqld.plist"])

        // An app's installer is read as before: its own package only.
        let app = try bundle("Applications/Foo.app", id: "com.foo.app")
        try file("usr/local/foo-data/data.db")
        let foo = packages(["com.foo.app": (1_700_000_000, ["Applications/Foo.app", "Applications/Foo.app/Contents/Info.plist"]),
                            "com.foo.data": (1_700_000_005, ["usr/local/foo-data", "usr/local/foo-data/data.db"])])
        let installed = try XCTUnwrap(InstalledApp(bundleURL: app))
        let appFound = relative(try await UninstallScanner(app: installed, finder: LeftoverFinder(library: library), packages: foo,
                                                           installedBundleIDs: ["com.foo.app"]).scan { _ in })
        XCTAssertEqual(appFound["Applications/Foo.app"]?.category, "Application")
        XCTAssertNil(appFound["usr/local/foo-data"])
    }

    func testLexicalPaths() {
        XCTAssertEqual(InstallerPackages.lexical("/usr/local/./bin/../mysql-8"), "/usr/local/mysql-8")
        XCTAssertEqual(InstallerPackages.lexical("/usr/local/mysql/"), "/usr/local/mysql")
    }
}
