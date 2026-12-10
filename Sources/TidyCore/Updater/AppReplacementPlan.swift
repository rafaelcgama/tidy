import Foundation

/// A replacement transaction. The old app is renamed, never deleted before its replacement opens.
public struct AppReplacementPlan: Sendable {
    public let current: URL
    public let staged: URL
    public let backup: URL

    public init(current: URL, staged: URL) throws {
        guard current.isFileURL, staged.isFileURL,
              current.pathExtension == "app", staged.pathExtension == "app",
              current.deletingLastPathComponent() == staged.deletingLastPathComponent(),
              current != staged, staged.lastPathComponent.hasPrefix(".Tidy-update-") else {
            throw TidyRelease.VerificationFailure("The staged update is not next to this app. Nothing was changed.")
        }
        self.current = current
        self.staged = staged
        backup = current.deletingLastPathComponent().appendingPathComponent(".Tidy-backup-\(UUID().uuidString).app")
    }

    public func arguments(waitingFor processID: Int32) throws -> [String] {
        try arguments(waitingFor: processID, opener: "/usr/bin/open")
    }

    // The alternate opener is used by filesystem tests, so no real application opens during tests.
    func arguments(waitingFor processID: Int32, opener: String) throws -> [String] {
        guard processID > 0 else { throw TidyRelease.VerificationFailure("Invalid process identity for app replacement.") }
        return ["-c", Self.script, "tidy-update", String(processID), current.path, staged.path, backup.path, opener]
    }

    private static let script = #"""
    remaining=300
    while kill -0 "$1" 2>/dev/null; do
      if [ "$remaining" -le 0 ]; then /bin/rm -rf "$3"; exit 1; fi
      /bin/sleep 0.2
      remaining=$((remaining - 1))
    done
    if [ -e "$4" ] || [ -L "$4" ]; then /bin/rm -rf "$3"; exit 1; fi
    if ! /bin/mv "$2" "$4"; then /bin/rm -rf "$3"; "$5" "$2"; exit 1; fi
    if /bin/mv "$3" "$2"; then
      if "$5" "$2"; then /bin/rm -rf "$4"; exit 0; fi
      if ! /bin/mv "$2" "$3"; then "$5" "$4"; exit 1; fi
    fi
    if [ -e "$2" ] || [ -L "$2" ]; then "$5" "$4"; exit 1; fi
    if /bin/mv "$4" "$2"; then /bin/rm -rf "$3"; "$5" "$2"; fi
    exit 1
    """#
}
