import Foundation

/// Finder's Trash, as the Dock opens it: what you deleted on this Mac, in iCloud Drive and on other disks.
/// Opening the ~/.Trash folder shows only this Mac's part, so Tidy asks Finder instead, which macOS lets
/// it do once you allow Tidy to control Finder (Privacy & Security › Automation).
public struct FinderTrash: Sendable {
    let osascript: URL

    public init(osascript: URL = URL(fileURLWithPath: "/usr/bin/osascript")) {
        self.osascript = osascript
    }

    static let arguments = ["-e", "tell application \"Finder\"", "-e", "open trash", "-e", "activate", "-e", "end tell"]
    /// A big Trash can take Finder minutes to empty; AppleScript's usual 2-minute wait would report that as a failure.
    /// Finder reports an error when asked to empty a Trash that's already empty, so that case is checked first.
    static let emptyArguments = ["-e", "with timeout of 600 seconds", "-e", "tell application \"Finder\"",
                                 "-e", "if (count of items of trash) is 0 then return \"already empty\"",
                                 "-e", "empty trash", "-e", "return \"emptied\"", "-e", "end tell", "-e", "end timeout"]

    /// What came of asking Finder to empty the Trash.
    public enum EmptyOutcome: Equatable, Sendable {
        case emptied
        /// There was nothing to empty.
        case alreadyEmpty
        /// macOS didn't let Tidy control Finder.
        case notAllowed
        /// Finder didn't answer in time; it may still be emptying.
        case stillEmptying
        /// Finder refused, with what it said.
        case failed(String)
    }

    /// Whether Finder opened it. The first time, macOS asks whether Tidy may control Finder and this waits
    /// for the answer, so call it off the main thread.
    public func open() -> Bool {
        (try? Subprocess.run(osascript, Self.arguments))?.status == 0
    }

    /// Asks Finder to empty its Trash, including items on other mounted volumes.
    public func empty() -> EmptyOutcome {
        guard let result = try? Subprocess.run(osascript, Self.emptyArguments) else {
            return .failed("Tidy couldn't ask Finder.")
        }
        guard result.status != 0 else {
            return result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "already empty" ? .alreadyEmpty : .emptied
        }
        let error = AppleScriptError(result.errors)
        switch error.code {
        case -1743: return .notAllowed      // "Not authorized to send Apple events to Finder."
        case -1712: return .stillEmptying   // "AppleEvent timed out."
        default: return .failed(error.message)
        }
    }
}
