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
                    errorMessage = "Connected drives changed during ejection. Eject again before unplugging."
                } else {
                    result = completed
                }
            } catch {
                errorMessage = "Couldn’t eject external drives. \(error.localizedDescription)"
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
        if let errorMessage { return errorMessage }
        guard let result else { return nil }
        if result.safeToUnplug { return "All external drives ejected. Safe to unplug." }
        if result.ejected.isEmpty && result.failed.isEmpty && result.remaining.isEmpty && result.verificationError == nil {
            return "No external drives to eject."
        }
        var messages: [String] = []
        if !result.ejected.isEmpty {
            messages.append("Ejected: \(result.ejected.map(\.name).joined(separator: ", ")).")
        }
        for failure in result.failed {
            messages.append("Keep \(failure.drive.name) connected: \(failure.reason)")
        }
        if !result.failed.isEmpty {
            messages.append("Close files and apps using these drives, then try again.")
        }
        let otherDrives = result.remaining.filter { remaining in
            !result.failed.contains { $0.drive.identifier == remaining.identifier }
        }
        if !otherDrives.isEmpty {
            messages.append("Not yet ejected: \(otherDrives.map(\.name).joined(separator: ", ")). Eject again before unplugging.")
        }
        if let error = result.verificationError {
            messages.append("Couldn’t verify all drives were ejected. Keep them connected and try again. \(error)")
        }
        return messages.joined(separator: "\n")
    }

    var hasWarning: Bool {
        errorMessage != nil || result.map { !$0.failed.isEmpty || !$0.remaining.isEmpty || $0.verificationError != nil } == true
    }
}
