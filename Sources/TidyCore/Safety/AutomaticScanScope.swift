import Foundation

/// Lexical checks run before looking up files. Explicit folder picks in Malware Scan have their own scope.
enum AutomaticScanScope {
    static func isPrivate(_ path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let path = (path as NSString).standardizingPath
        let roots = ["Documents", "Downloads", "Desktop", "Music", "Movies", "Pictures", "Library/Mail",
                     "Library/Messages", "Library/Containers", "Library/Group Containers", "Library/Mobile Documents",
                     "Library/CloudStorage", "Library/Application Support/MobileSync"]
        return path == "/Volumes" || path.hasPrefix("/Volumes/") || roots.contains {
            let root = home.path + "/" + $0
            return path == root || path.hasPrefix(root + "/")
        }
    }

    static func isMediaData(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["com.apple.music", "com.apple.itunes", "com.apple.amp", "com.apple.medialibrary",
                "com.apple.mediaanalysis", "com.apple.mediaremote", "com.apple.tv"].contains(where: name.hasPrefix)
    }
}
