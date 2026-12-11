import Foundation

/// Decides whether an app (or a plug-in, see `PluginInventory`) dragged onto the Uninstaller may be opened. It
/// looks only at the path, before anything of it is read, so one Tidy must never touch (in Downloads) is never opened.
public enum DroppedApp {
    public enum Verdict: Equatable {
        case accepted(URL)
        /// Why not, in words for whoever dragged it.
        case refused(String)
    }

    public static func check(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Verdict {
        let kind = url.pathExtension.lowercased()
        guard url.isFileURL, kind == "app" || PluginInventory.extensions.contains(kind) else {
            return .refused("That isn't an app or a plug-in.")
        }
        // Lexical, so ".." can't lead into Downloads; macOS volumes ignore case, so this does too.
        let path = (url.path as NSString).standardizingPath
        let lowered = path.lowercased()
        let downloads = ((home.path as NSString).standardizingPath + "/Downloads").lowercased()
        if lowered.hasPrefix(downloads + "/") {
            return .refused(kind == "app" ? "Tidy never opens your Downloads folder. Move the app to Applications first, then pick it in the list."
                                          : "Tidy never opens your Downloads folder.")
        }
        let parts = lowered.split(separator: "/").map(String.init)
        if parts.contains(".trash") || parts.contains(".trashes") {
            return .refused("That's already in the Trash.")
        }
        if lowered.hasPrefix("/system/") {
            return .refused("What comes with macOS can't be removed.")
        }
        if parts.dropLast().contains(where: { $0.hasSuffix(".app") }) {
            return .refused("That's part of another app. Drag the app itself.")
        }
        if parts.dropLast().contains(where: { PluginInventory.extensions.contains(($0 as NSString).pathExtension) }) {
            return .refused("That's part of another plug-in. Drag that one itself.")
        }
        return .accepted(URL(fileURLWithPath: path, isDirectory: true))
    }
}
