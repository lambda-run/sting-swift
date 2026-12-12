import StingProtocol

// MARK: - Pairing credentials

extension WorkspaceError {
    static let savedPairingChanged = WorkspaceError.invalid("The saved pairing changed. Reopen phone sharing.")
    static let pairingCodeRequired = WorkspaceError.invalid("Enter the eight-digit code shown on your Mac.")
    static let pairingCodeCreationFailed = WorkspaceError.invalid("Could not create a pairing code.")
    static let pairingCodeExpired = WorkspaceError.invalid("This pairing code expired or reached its attempt limit. Generate a new code on your Mac.")
    static let invalidConnectionAddress = WorkspaceError.invalid("Invalid connection address.")
    static let invalidPairingDetails = WorkspaceError.invalid("Invalid Sting pairing details.")
    static let connectionAddressLimitExceeded = WorkspaceError.invalid("Too many connection addresses.")
    static let pairingKeyGenerationFailed = WorkspaceError.invalid("Could not generate a pairing key.")
    static let pairingLinkRequired = WorkspaceError.invalid("Scan or paste a Sting pairing link from your Mac.")
    static let invalidPairingLink = WorkspaceError.invalid("Invalid Sting pairing link.")
    static let invalidConnectionAddresses = WorkspaceError.invalid("Invalid connection addresses.")
    static let savedPairingReadFailed = WorkspaceError.invalid("Could not read saved pairing from Keychain.")
    static let savedPairingWriteFailed = WorkspaceError.invalid("Could not save pairing in Keychain.")
    static let savedPairingRemovalFailed = WorkspaceError.invalid("Could not remove saved pairing.")
}

// MARK: - Workspace transport

extension WorkspaceError {
    static let phoneReplyTooLarge = WorkspaceError.invalid("Workspace reply is too large for the phone connection.")
    static let invalidFrameSize = WorkspaceError.invalid("Invalid workspace frame size.")
    static let unexpectedFrameData = WorkspaceError.invalid("Unexpected workspace frame data.")
    static let macConnectionClosed = WorkspaceError.invalid("The Mac connection closed.")
    static let incompatibleMacResponse = WorkspaceError.invalid("The Mac returned an incompatible response.")
    static let savedDocumentMissingOnMac = WorkspaceError.invalid("The Mac did not return the saved document.")
    static let phoneCompletionUnavailable = WorkspaceError.invalid("Shell completion is not available on the phone yet.")
    static let unsupportedPhoneRequest = WorkspaceError.invalid("Unsupported phone request.")
    static let macResourceCreationRequired = WorkspaceError.invalid("Create this resource on your Mac.")
    static let macModelRequired = WorkspaceError.invalid("Connect a model in Sting on your Mac before sending.")
    static let phoneOperationUnavailable = WorkspaceError.invalid("This operation is not available from the phone yet.")
    static let macConnectionManagementRequired = WorkspaceError.invalid("Manage connections and file access on your Mac.")
    static let macOperationManagementRequired = WorkspaceError.invalid("Manage this operation on your Mac.")
}

// MARK: - Code pairing

extension WorkspaceError {
    static let codePairingTimedOut = WorkspaceError.invalid("Code pairing timed out. Try again while both devices are nearby.")
    static let pairingMessageTooLarge = WorkspaceError.invalid("Pairing message exceeded its size limit.")
    static let codePairingStartFailed = WorkspaceError.invalid("Could not begin secure code pairing.")
    static let invalidPairingResponse = WorkspaceError.invalid("Invalid pairing response.")
    static let pairingCodeMismatch = WorkspaceError.invalid("The pairing code did not match. Check the current code on your Mac.")
    static let unsupportedCodePairingVersion = WorkspaceError.invalid("Unsupported code pairing version.")
    static let pairingUnauthorized = WorkspaceError.invalid("Code pairing was not authorized.")
}
