import StingProtocol

// MARK: - Settings

extension WorkspaceError {
    static let settingsStorageUnavailable = WorkspaceError.invalid("Settings storage is not ready")
}
