import Foundation

public enum WorkspaceError: Error, LocalizedError, Sendable {
    case invalid(String)
    case fileAccessDenied(String)
    public var errorDescription: String? {
        switch self {
        case .invalid(let message), .fileAccessDenied(let message): message
        }
    }
    public static func isFileAccessDenied(_ error: any Error) -> Bool {
        func denied(_ error: any Error, depth: Int) -> Bool {
            guard depth < 8 else { return false }
            if case .fileAccessDenied = error as? WorkspaceError { return true }
            let value = error as NSError
            if value.domain == NSCocoaErrorDomain
                && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(value.code)
            {
                return true
            }
            if value.domain == NSPOSIXErrorDomain
                && [Int(POSIXErrorCode.EACCES.rawValue), Int(POSIXErrorCode.EPERM.rawValue)]
                    .contains(value.code)
            {
                return true
            }
            if let underlying = value.userInfo[NSUnderlyingErrorKey] as? any Error {
                return denied(underlying, depth: depth + 1)
            }
            return false
        }
        return denied(error, depth: 0)
    }
}

// MARK: - Shared workspace requirements

extension WorkspaceError {
    package static let invalidAPIKey = WorkspaceError.invalid("Enter a valid API key.")
    package static let modelIDRequired = WorkspaceError.invalid("Enter a model ID")
    package static let executionMachineRequired = WorkspaceError.invalid("Execution target must be a machine.")
}

// MARK: - Execution targets

extension WorkspaceError {
    static let executionResourceMissing = WorkspaceError.invalid("The execution resource no longer exists.")
    static let executionMachineMissing = WorkspaceError.invalid("The execution machine no longer exists. Select a machine again.")
    static let executionMachineMismatch = WorkspaceError.invalid("The execution resource does not match its machine.")
}

// MARK: - Keyboard commands

extension WorkspaceError {
    static let unsupportedKeymapVersion = WorkspaceError.invalid("Unsupported keymap version")
    static let duplicateCommandID = WorkspaceError.invalid("Duplicate command ID")

    static func unknownCommand(_ id: String) -> WorkspaceError {
        .invalid("Unknown command: \(id)")
    }

    static func invalidKeySequence(_ sequence: String) -> WorkspaceError {
        .invalid("Invalid key sequence: \(sequence)")
    }

    static func reservedRepeatCount(_ chord: String) -> WorkspaceError {
        .invalid("\(chord) starts with a reserved repeat-count digit")
    }

    static let shortcutCharacterRequired = WorkspaceError.invalid("Confirmation shortcuts must be single characters")

    static func globalShortcutModifierRequired(_ chord: String) -> WorkspaceError {
        .invalid("Global shortcut \(chord) needs cmd or ctrl so it cannot consume typed text")
    }

    static func reservedMacShortcut(_ chord: String) -> WorkspaceError {
        .invalid("\(chord) is reserved for standard Mac editing or window commands")
    }

    static func conflictingShortcuts(command: String, existingCommand: String, chord: String) -> WorkspaceError {
        .invalid("\(command) conflicts with \(existingCommand): \(chord)")
    }
}

// MARK: - Computed columns

extension WorkspaceError {
    static let columnTextTooLarge = WorkspaceError.invalid("Column text exceeds 4096 bytes.")
    static let numericUnitOnTextColumn = WorkspaceError.invalid("Text columns cannot have numeric units.")
    static let textColumnSourceRequired = WorkspaceError.invalid("Text display requires text or a collector source.")
    static let invalidTextColumn = WorkspaceError.invalid("Text columns need bounded text, no units or sparkline.")
    static let incompatibleColumnUnit = WorkspaceError.invalid("The column unit has different dimensions from its source metric.")
}

// MARK: - Keyboard input

extension WorkspaceError {
    static func invalidShortcut(_ shortcut: String) -> WorkspaceError {
        .invalid("Invalid shortcut: \(shortcut)")
    }

    static func unknownShortcutModifier(_ shortcut: String) -> WorkspaceError {
        .invalid("Unknown modifier in \(shortcut)")
    }
}

// MARK: - Local file drops

extension WorkspaceError {
    static let localDropDestinationRequired = WorkspaceError.invalid("Choose a local destination folder.")
    static let localDropFilesRequired = WorkspaceError.invalid("Select local files or folders to move.")
    static let nestedFolderMoveRequired = WorkspaceError.invalid("Only nested folders can be moved. Folder copies are not supported.")
    static let overlappingDropPaths = WorkspaceError.invalid("A folder cannot be moved into or alongside its own contents.")
    static let externalDropRequiresCopy = WorkspaceError.invalid("External drops can copy local files.")

    static func dropFileLimitExceeded(_ limit: Int) -> WorkspaceError {
        .invalid("Drop up to \(limit) items at a time.")
    }

    static let absoluteDropPathRequired = WorkspaceError.invalid("Select an absolute local file path.")
    static let fileAlreadyInDestination = WorkspaceError.invalid("That item is already in the destination folder.")
    static let duplicateDropFilename = WorkspaceError.invalid("Two of the dropped items have the same name.")
}

// MARK: - Workspace validation

extension WorkspaceError {
    static func unsupportedWorkspaceVersion(_ version: Int) -> WorkspaceError {
        .invalid("Unsupported workspace version \(version)")
    }

    static let duplicateResourceID = WorkspaceError.invalid("Duplicate resource ID")
    static let invalidMessageParticipant = WorkspaceError.invalid("Invalid message participant")

    static func missingParentResource(_ id: String) -> WorkspaceError {
        .invalid("Missing parent: \(id)")
    }

    static let resourceContainsItself = WorkspaceError.invalid("A resource cannot contain itself")
}

// MARK: - Client capabilities

extension WorkspaceError {
    static let unsupportedVMCredentials = WorkspaceError.invalid("This client does not support VM credentials.")
    static let unsupportedTerminalInput = WorkspaceError.invalid("This client does not support terminal input.")
    static let unsupportedAccountPools = WorkspaceError.invalid("This client does not support account pools.")
    static let unsupportedTerminalResize = WorkspaceError.invalid("This client does not support terminal resizing.")
}

// MARK: - Pane arrangements

extension WorkspaceError {
    static let paneArrangementTooLarge = WorkspaceError.invalid("Pane arrangement is too large")
    static let invalidPaneChangeCount = WorkspaceError.invalid("Provide 1-32 pane changes")
    static let invalidPaneSelectorOrRatio = WorkspaceError.invalid("Invalid pane selector or ratio; ratios must be 0.2-0.8")
    static let invalidPaneMove = WorkspaceError.invalid("Move requires a position; center requires a target pane")
    static let invalidPaneResize = WorkspaceError.invalid("Resize requires axis and ratio")
    static let invalidPaneVisibility = WorkspaceError.invalid("Only navigation and inspector can be shown or hidden")
}

// MARK: - Removal selection

extension WorkspaceError {
    static let removalSelectionRequired = WorkspaceError.invalid("Select items to remove.")
    static let removalSelectionChanged = WorkspaceError.invalid("The selection changed. Select the items again.")
    static let remoteTrashUnavailable = WorkspaceError.invalid("Remote Trash is not supported yet. Deselect the remote files before removing this group.")
}

// MARK: - Settings and navigation

extension WorkspaceError {
    static func unknownSetting(_ path: String) -> WorkspaceError {
        .invalid("Unknown setting: \(path)")
    }

    static let invalidViewIntent = WorkspaceError.invalid("Invalid view intent")
    static let workspaceAndLocalFolderRequired = WorkspaceError.invalid("Select a local folder and a workspace.")
    static let workspaceFolderRequired = WorkspaceError.invalid("Select a folder to add to the workspace.")
    static let localWorkspaceFolderRequired = WorkspaceError.invalid("Only local folders can be linked to a workspace.")
}
