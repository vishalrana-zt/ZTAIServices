import Foundation

/// Runs at most one download per name at a time, and never keeps anyone waiting long for it.
actor BackgroundDownloads {
    static let speechFiles = BackgroundDownloads()

    private var running: [String: Task<Bool, Never>] = [:]

    /// Starts the download, or joins the one already running.
    @discardableResult
    func start(_ name: String, download: @escaping @Sendable () async throws -> Void) -> Task<Bool, Never> {
        if let current = running[name] { return current }
        let task = Task(priority: .utility) {
            // A failed download is tried again by the next recording.
            let didSucceed: Bool
            do {
                try await download()
                didSucceed = true
            } catch {
                didSucceed = false
            }
            running[name] = nil
            return didSucceed
        }
        running[name] = task
        return task
    }

    /// Returns true when the download succeeded within the limit. After the limit it carries on by itself.
    func start(
        _ name: String,
        waitingUpTo seconds: TimeInterval,
        download: @escaping @Sendable () async throws -> Void
    ) async -> Bool {
        let task = start(name, download: download)
        guard await BoundedWait.run(seconds: seconds, operation: { _ = await task.value }) else { return false }
        return await task.value
    }
}
