import Combine
import Foundation
import TidyCore

/// Shared by Smart Care and the menu bar so they never start competing Mail requests.
@MainActor
final class MailJunkModel: ObservableObject {
    static let shared = MailJunkModel()

    enum Status: Equatable {
        case ready
        case marking
        case finished(MailJunk.Outcome)
    }

    @Published private(set) var status: Status = .ready

    var isMarking: Bool { status == .marking }

    var hasWarning: Bool {
        switch status {
        case .finished(.notAllowed), .finished(.failed), .finished(.partiallyMarked): return true
        default: return false
        }
    }

    var feedback: String? {
        switch status {
        case .ready: return nil
        case .marking: return "Marking Junk and Trash as read…"
        case .finished(.marked(0)): return "The last check found no unread messages in Junk and Trash."
        case .finished(.marked(1)): return "Marked 1 message as read in Junk and Trash."
        case .finished(.marked(let count)): return "Marked \(count) messages as read in Junk and Trash."
        case .finished(.partiallyMarked(let count, let failed)):
            return "Marked \(count) messages as read. \(failed) mailbox checks failed; try again after checking Mail."
        case .finished(.notAllowed): return "macOS didn't let Tidy control Mail. You can allow it under System Settings › Privacy & Security › Automation."
        case .finished(.failed(let reason)): return "Couldn't mark Mail as read. \(reason)"
        }
    }

    func markRead() {
        guard !isMarking else { return }
        status = .marking
        Task {
            status = .finished(await Task.detached { MailJunk().markRead() }.value)
        }
    }
}
