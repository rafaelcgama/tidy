import Foundation

/// Which apps Homebrew installed (as casks), so the Uninstaller can let Homebrew forget them when they go.
/// Otherwise Homebrew keeps listing a removed app as installed and tries to update it.
public struct HomebrewCasks: Sendable, Equatable {
    /// Cask token by app path, as Homebrew put each app: "/Applications/Zoom.app" -> "zoom".
    public let tokens: [String: String]

    public init(tokens: [String: String] = [:]) {
        self.tokens = tokens
    }

    /// The cask behind an app: by its path, or else by its name when only one cask has an app named so
    /// (Homebrew may have been told to put apps in ~/Applications).
    public func token(for appURL: URL) -> String? {
        if let token = tokens[appURL.path] { return token }
        let name = appURL.lastPathComponent
        let matches = Set(tokens.filter { URL(fileURLWithPath: $0.key).lastPathComponent == name }.values)
        return matches.count == 1 ? matches.first : nil
    }

    /// Cask tokens are lowercase letters, digits and - _ . + @; anything else isn't passed to brew.
    public static func isValidToken(_ token: String) -> Bool {
        guard let first = token.first, first.isLetter || first.isNumber, token.count <= 128 else { return false }
        return token.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || "-_.+@".contains($0) }
    }

    /// Reads `brew info --json=v2 --installed --cask`. Each "app" artifact names the app, and newer Homebrew
    /// also gives where it went ("target"); older Homebrew put apps in /Applications unless told otherwise.
    public static func parse(_ data: Data) -> HomebrewCasks {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]] else { return HomebrewCasks() }
        var tokens: [String: String] = [:]
        for cask in casks.prefix(5_000) {
            guard let token = cask["token"] as? String, isValidToken(token),
                  let artifacts = cask["artifacts"] as? [[String: Any]] else { continue }
            for artifact in artifacts {
                guard let args = artifact["app"] as? [Any], let source = args.first as? String else { continue }
                let path: String
                if let target = artifact["target"] as? String, target.hasPrefix("/") {
                    path = target
                } else {
                    let renamed = args.dropFirst().compactMap { ($0 as? [String: Any])?["target"] as? String }.first
                    let name = renamed ?? URL(fileURLWithPath: source).lastPathComponent
                    path = name.hasPrefix("/") ? name : "/Applications/" + URL(fileURLWithPath: name).lastPathComponent
                }
                guard path.hasSuffix(".app"), !path.split(separator: "/").contains("..") else { continue }
                tokens[path] = token
            }
        }
        return HomebrewCasks(tokens: tokens)
    }

    /// Asks Homebrew which casks are installed. Nil when Homebrew isn't installed or can't answer (busy updating).
    public static func installed() async -> HomebrewCasks? {
        guard Homebrew.executable != nil,
              let data = try? await Homebrew.run(["info", "--json=v2", "--installed", "--cask"]) else { return nil }
        return parse(data)
    }

    /// Whether Homebrew still has the cask installed: its folder in the Caskroom next to brew.
    public static func isInstalled(_ token: String, brew: URL? = Homebrew.executable) -> Bool {
        guard isValidToken(token), let brew else { return false }
        let caskroom = brew.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Caskroom")
        return FileManager.default.fileExists(atPath: caskroom.appendingPathComponent(token).path)
    }

    /// The app is already in Quarantine (or the Trash), so `--force` lets Homebrew finish without it. This
    /// runs Homebrew's own uninstall steps for the cask, which can't be undone from Quarantine.
    public static func uninstallArguments(_ token: String) -> [String] {
        ["uninstall", "--cask", "--force", "--", token]
    }

    /// The same, as a command to paste into Terminal.
    public static func terminalCommand(_ token: String) -> String {
        "brew uninstall --cask --force " + token
    }

    /// Lets Homebrew forget the cask. Throws Homebrew's own message when it can't.
    public static func uninstall(_ token: String) async throws {
        guard isValidToken(token) else { throw PackageToolError("That isn't a Homebrew cask name.") }
        _ = try await Homebrew.run(uninstallArguments(token))
    }
}
