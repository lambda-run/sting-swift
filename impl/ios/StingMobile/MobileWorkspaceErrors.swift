import StingProtocol

extension WorkspaceError {
    static let macConversationCreationFailed = WorkspaceError.invalid("The Mac did not create a conversation.")
    static let documentSaveMismatch = WorkspaceError.invalid("The save response did not match this document.")
}
