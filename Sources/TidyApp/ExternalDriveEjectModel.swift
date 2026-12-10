import AppKit
import Combine
import TidyCore

/// Lives with the app, so reopening the panel cannot start a second ejection.
@MainActor
final class ExternalDriveEjectModel: ObservableObject {
    @Published private(set) var isEjecting = false
    @Published private(set) var result: ExternalDriveEjector.Result?
    @Published private(set) var errorMessage: String?
    private var driveChanges: AnyCancellable?
    private var connectionRevision = 0

    init() {
        let notifications = NSWorkspace.shared.notificationCenter
        driveChanges = notifications.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: notifications.publisher(for: NSWorkspace.didWakeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.connectionRevision += 1
                self.clearFeedback()
            }
    }

    func ejectAll() {
        guard !isEjecting else { return }
        isEjecting = true
        result = nil
        errorMessage = nil
        let revision = connectionRevision
        Task {
            defer { isEjecting = false }
            do {
                let completed = try await Task.detached(priority: .userInitiated) {
                    try ExternalDriveEjector().ejectAll()
                }.value
                if revision != connectionRevision && completed.safeToUnplug {
                    errorMessage = "Connected volumes changed. Try Eject All again before unplugging."
                } else {
                    result = completed
                }
            } catch {
                errorMessage = "Couldn’t verify connected devices. \(error.localizedDescription)"
            }
        }
    }

    /// A previous success applies to that click, not to devices attached later.
    func clearFeedback() {
        guard !isEjecting else { return }
        result = nil
        errorMessage = nil
    }

    var feedback: String? {
        errorMessage ?? result?.feedback
    }

    var hasWarning: Bool {
        errorMessage != nil || result.map { !$0.failed.isEmpty || !$0.remaining.isEmpty || $0.verificationError != nil } == true
    }
}
