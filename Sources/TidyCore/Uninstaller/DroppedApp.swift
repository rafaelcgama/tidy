import Foundation

/// Decides whether an app dragged onto the Uninstaller may be opened. It looks only at the path, before
/// anything of the app is read, so an app Tidy must never touch (one in Downloads) is never opened.
public enum DroppedApp {
    public enum Verdict: Equatable {
        case accepted(URL)
        /// Why not, in words for whoever dragged it.
        case refused(String)
    }

    public static func check(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Verdict {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return .refused("That isn't an app.") }
        // Lexical, so ".." can't lead into Downloads; macOS volumes ignore case, so this does too.
        let path = (url.path as NSString).standardizingPath
        let lowered = path.lowercased()
        let downloads = ((home.path as NSString).standardizingPath + "/Downloads").lowercased()
        if lowered.hasPrefix(downloads + "/") {
            return .refused("Tidy never opens your Downloads folder. Move the app to Applications first, then pick it in the list.")
        }
        let parts = lowered.split(separator: "/").map(String.init)
        if parts.contains(".trash") || parts.contains(".trashes") {
            return .refused("That app is already in the Trash.")
        }
        if lowered.hasPrefix("/system/") {
            return .refused("Apps that come with macOS can't be removed.")
        }
        if parts.dropLast().contains(where: { $0.hasSuffix(".app") }) {
            return .refused("That's part of another app. Drag the app itself.")
        }
        return .accepted(URL(fileURLWithPath: path, isDirectory: true))
    }
}
