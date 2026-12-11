import Foundation

/// What the Uninstaller lists besides apps, as AppCleaner does: plug-ins (settings panes, screen savers,
/// Quick Look and Spotlight add-ons, browser and audio plug-ins) and old Dashboard widgets, from your
/// Library and the one all users share. Apple's own are left out: macOS needs them.
public enum PluginInventory {
    public struct Kind: Sendable, Hashable, Identifiable {
        public let title: String
        /// Relative to a Library folder.
        public let folder: String
        /// Lowercased file extensions.
        public let extensions: Set<String>

        public var id: String { folder }
    }

    public static let plugins: [Kind] = [
        Kind(title: "Settings panes", folder: "PreferencePanes", extensions: ["prefpane"]),
        Kind(title: "Screen savers", folder: "Screen Savers", extensions: ["saver", "qtz"]),
        Kind(title: "Quick Look", folder: "QuickLook", extensions: ["qlgenerator"]),
        Kind(title: "Spotlight", folder: "Spotlight", extensions: ["mdimporter"]),
        Kind(title: "Internet plug-ins", folder: "Internet Plug-Ins", extensions: ["plugin", "webplugin"]),
        Kind(title: "Audio plug-ins", folder: "Audio/Plug-Ins/Components", extensions: ["component"]),
        Kind(title: "Audio devices", folder: "Audio/Plug-Ins/HAL", extensions: ["driver", "plugin"]),
    ]

    /// Dashboard widgets, gone since macOS 10.15. Today's widgets live inside their apps and go with them.
    public static let widgets = Kind(title: "Widgets", folder: "Widgets", extensions: ["wdgt"])

    /// Every extension any kind lists.
    public static let extensions: Set<String> = (plugins + [widgets]).reduce(into: []) { $0.formUnion($1.extensions) }

    /// Your Library, then the one all users share.
    public static func defaultLibraries(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [home.appendingPathComponent("Library"), URL(fileURLWithPath: "/Library")]
    }

    /// What's in this kind's folders, by name.
    public static func items(of kind: Kind, libraries: [URL] = defaultLibraries()) -> [InstalledApp] {
        let fm = FileManager.default
        var found: [InstalledApp] = []
        for library in libraries {
            let folder = library.appendingPathComponent(kind.folder)
            guard let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { continue }
            for child in children where kind.extensions.contains(child.pathExtension.lowercased()) {
                guard let item = InstalledApp(pluginURL: child), !item.bundleID.lowercased().hasPrefix("com.apple.") else { continue }
                found.append(item)
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The folders the lists come from, so the screen can follow what's added or removed there.
    public static func folders(libraries: [URL] = defaultLibraries()) -> [URL] {
        libraries.flatMap { library in (plugins + [widgets]).map { library.appendingPathComponent($0.folder) } }
    }
}
