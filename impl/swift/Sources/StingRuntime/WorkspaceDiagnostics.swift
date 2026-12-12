import Foundation
import StingProtocol
import StingProviders

extension WorkspaceError {
    static let remoteImageRequiresLocalFile = WorkspaceError.invalid("Image inspection currently requires a local image file.")
    static let remoteFileIsBinary = WorkspaceError.invalid("This remote file is binary. Open a shell on its machine to inspect it.")
    static let itemMissing = WorkspaceError.invalid("Item no longer exists")
    static let hexViewRequiresFile = WorkspaceError.invalid("Select a file for hex view.")
    static let fileIdentityChanged = WorkspaceError.invalid("This resource is no longer the same file.")
    static let editingContentChanged = WorkspaceError.invalid("The content changed while you were editing")
    static let remoteEditingUnavailable = WorkspaceError.invalid("Remote file editing and hex view are not implemented yet.")
    static let resourceChangedWhileReading = WorkspaceError.invalid("The resource changed while loading. Please reopen it.")
    static let resourceMissing = WorkspaceError.invalid("Resource not found")
    static let resourceMoveCycle = WorkspaceError.invalid("An item cannot be moved inside itself")
    static let workingDirectoryRequired = WorkspaceError.invalid("Choose an existing working directory")
    static let compactionChatRequired = WorkspaceError.invalid("Choose an existing chat to compact.")
    static let messageIDInUse = WorkspaceError.invalid("This message ID is already in use.")
    static let compactionMessagesRequired = WorkspaceError.invalid("Open a conversation with messages to compact.")
    static let chatUnavailable = WorkspaceError.invalid("This chat is unavailable.")
    static let compactionReplyRunning = WorkspaceError.invalid("Wait for the current reply to finish before compacting this branch.")
}

enum WorkspaceChatReceipt {
    static let author = "Sting"

    static func compactionBody(before: Int, after: Int) -> String {
        guard after < before else {
            return "This branch is already compact. The next message will use its current context."
        }
        return "Compacted this branch from \(before.formatted()) to \(after.formatted()) estimated context bytes. The full transcript is still available."
    }
}

enum WorkspaceAgentDiagnostic {
    static let resourceUnavailable = "Agent resource is unavailable."
    static let localModelDisconnected = "Connect LocalModel in Settings > Model Accounts."
    static let invalidTask = "Connect a model and enter a task of at most 32768 bytes."
    static let toolsRequired = "Choose a model connection with tool calling to run a task team."
    static let invalidParent = "Choose a project, folder, or workspace for this agent."
    static let invalidAgent = "Check the agent name, objective, and model connection."
    static let requestInUse = "This agent request is already in use."
    static let agentBusy = "This agent is still working. Wait for its reply or stop its current run."
    static let activeRunRequired = "An agent handoff needs an active model run."
    static let taskAgentRequired = "Choose an agent belonging to this task."
    static let connectedAgentRequired = "Choose a connected agent in this workspace."
    static let recursiveHandoff = "An agent cannot delegate back into its active handoff chain."
    static let depthLimit = "Stopped after 8 nested agent handoffs."
    static let handoffLimit = "Stopped after 32 agent handoffs for this request."
    static func duplicateServer(_ id: String) -> String {
        "Duplicate MCP server ID: \(id)"
    }
    static func serverUnavailable(_ id: String, reason: String) -> String {
        "MCP server \(id) unavailable: \(reason)"
    }
    static func invalidServerConfiguration(_ error: Error) -> String {
        "Could not load \(MCPToolServer.Configuration.filename): \(error.localizedDescription)"
    }
}

// MARK: - Columns and conversations

extension WorkspaceError {
    static let missingColumnDefinition = WorkspaceError.invalid("Missing column definition.")
    static let missingResourceID = WorkspaceError.invalid("Missing resource ID")
    static let invalidConversationFolder = WorkspaceError.invalid("Invalid conversation folder path")

    static func externalConversationEdits(_ path: String) -> WorkspaceError {
        .invalid("External edits found in \(path). Saved workspace is intact; import or move this file before exporting again.")
    }
}

// MARK: - Daemon requests

extension WorkspaceError {
    static let unsupportedProtocolVersion = WorkspaceError.invalid("Unsupported protocol version")
    static let multipleRequestOperations = WorkspaceError.invalid("Send one operation per request")
}

// MARK: - File access

extension WorkspaceError {
    static let localFileGrantRequired = WorkspaceError.invalid("Only local file-access grants are accepted.")
    static let fileBookmarksUnavailable = WorkspaceError.invalid("macOS file-access bookmarks are unavailable on Linux. Use the daemon account's filesystem permissions.")

    static func fileNoLongerExists(_ path: String) -> WorkspaceError {
        .invalid("This file no longer exists: \(path)")
    }
}

// MARK: - Image previews

extension WorkspaceError {
    static let imageReadLimitExceeded = WorkspaceError.invalid("Image exceeds the 20 MiB reading limit.")
    static let imageDecodingFailed = WorkspaceError.invalid("This image could not be decoded.")
    static let imageResizeFailed = WorkspaceError.invalid("Image could not be reduced to the preview size limit.")
    static let unsupportedHostImage = WorkspaceError.invalid("Use a PNG, JPEG, GIF or WebP image smaller than 512 KiB on this host.")
}

// MARK: - File transfers and Trash

extension WorkspaceError {
    static let dropRequiresFiles = WorkspaceError.invalid("Only regular files, file links and nested folders can be moved. Only files can be copied.")

    static func droppedFileChanged(_ path: String) -> WorkspaceError {
        .invalid("This item changed after the drop: \(path)")
    }

    static let copiedFileChanged = WorkspaceError.invalid("The copy changed before undo.")

    static func destinationFolderMissing(_ path: String) -> WorkspaceError {
        .invalid("The destination is no longer a folder: \(path)")
    }

    static func destinationFileExists(_ path: String) -> WorkspaceError {
        .invalid("An item already exists at \(path).")
    }

    static func partialFileTransfer(action: String, completed: Int, detail: String) -> WorkspaceError {
        .invalid("Sting \(action) \(completed) item(s) before stopping. \(detail)")
    }

    static func filePathAccessDenied(path: String, detail: String) -> WorkspaceError {
        .fileAccessDenied("Access denied: \(path). \(detail)")
    }

    static func trashRollbackFailed(paths: String, detail: String) -> WorkspaceError {
        .invalid("Could not finish moving the group or restore every file. Check Trash for: \(paths). \(detail)")
    }

    static let trashLocationMissing = WorkspaceError.invalid("macOS did not return the Trash location.")
    static let systemTrashUnavailable = WorkspaceError.invalid("Moving files to Trash is unavailable on Linux. No files were removed.")

    static func trashRestoreConflict(_ path: String) -> WorkspaceError {
        .invalid("Cannot undo: a new item already exists at \(path).")
    }

    static let trashedItemMissing = WorkspaceError.invalid("Cannot undo: the item is no longer in Trash.")
}

// MARK: - Daemon replies

extension WorkspaceError {
    static let daemonResponseTooLarge = WorkspaceError.invalid("Daemon response exceeded 16 MiB")
    static let daemonNotRunning = WorkspaceError.invalid("The daemon is not running")
    static let daemonTimedOut = WorkspaceError.invalid("The daemon did not respond within 15 seconds.")
    static let daemonCompletionsMissing = WorkspaceError.invalid("The daemon did not return shell completions.")
    static let daemonBinaryDocumentMissing = WorkspaceError.invalid("No binary document returned")
    static let daemonSavedDocumentMissing = WorkspaceError.invalid("Daemon did not return the saved document")
}

// MARK: - VM provider requests

extension WorkspaceError {
    static func invalidVMID(_ name: String) -> WorkspaceError {
        .invalid("The provider returned an invalid VM ID for \(name).")
    }

    static func unexpectedVMState(provider: String, id: String, state: String?) -> WorkspaceError {
        .invalid("\(provider) VM \(id) reached state \(state ?? "unknown").")
    }

    static func vmReadinessTimedOut(provider: String, id: String) -> WorkspaceError {
        .invalid("\(provider) VM \(id) did not become ready.")
    }

    static func invalidVMHTTPResponse(_ provider: String) -> WorkspaceError {
        .invalid("\(provider) returned an invalid HTTP response.")
    }

    static func vmHTTPRequestFailed(provider: String, status: Int, method: String, path: String) -> WorkspaceError {
        .invalid("\(provider) returned HTTP \(status) for \(method) \(path.isEmpty ? "VM collection" : path).")
    }
}

// MARK: - Web requests

extension WorkspaceError {
    static let secureFetchURLRequired = WorkspaceError.invalid("Fetch requires an HTTPS URL without embedded credentials.")
    static let fetchResponseMissing = WorkspaceError.invalid("Fetch returned no HTTP response.")

    static func fetchHTTPFailure(url: String, status: Int) -> WorkspaceError {
        .invalid("Fetch of \(url) returned HTTP \(status).")
    }
}

// MARK: - Task commands

extension WorkspaceError {
    static let invalidTaskChatCommand = WorkspaceError.invalid("Choose an available chat and enter a valid /task command.")
    static let taskChatRequestIDInUse = WorkspaceError.invalid("This chat request ID is already in use.")
    static let workspaceTaskRequired = WorkspaceError.invalid("Choose a task in this workspace. Use /task list for IDs.")
    static let taskCoordinatorUnavailable = WorkspaceError.invalid("The task’s coordinator is unavailable.")
    static let taskModelUnavailable = WorkspaceError.invalid("The task’s model is unavailable.")
    static let taskStartModelRequired = WorkspaceError.invalid("Connect a model before starting a task.")
    static let taskStartFailed = WorkspaceError.invalid("The task did not start.")
    static let invalidTaskVMProvider = WorkspaceError.invalid("Choose freestyle or boat for the VM provider.")
    static let taskChatRequired = WorkspaceError.invalid("Task tools require an active workspace chat.")
    static let taskManagementChatRequired = WorkspaceError.invalid("Manage task teams from an ordinary chat or use /task directly.")
    static let invalidTaskToolResult = WorkspaceError.invalid("The task tool returned an invalid result.")
}

// MARK: - Task VMs

extension WorkspaceError {
    static let taskVMUnavailable = WorkspaceError.invalid("The task’s VM is no longer available.")

    static func vmProviderConnectionRequired(_ provider: String) -> WorkspaceError {
        .invalid("Connect \(provider) in Settings > VM Providers.")
    }

    static func vmCreationFailed(provider: String, name: String, detail: String) -> WorkspaceError {
        .invalid("Couldn’t create \(provider) VM sting-\(name). \(detail)")
    }

    static let invalidVMCommand = WorkspaceError.invalid("Enter a VM command of at most 64 KiB.")
}

// MARK: - Workspace resources and conversations

extension WorkspaceError {
    static let filesystemRootMoveForbidden = WorkspaceError.invalid("Filesystem roots belong to their machine and cannot be moved. Add a directory shortcut instead.")
    static let invalidCompletionRequest = WorkspaceError.invalid("Invalid completion request.")
    static let completionWorkingDirectoryRequired = WorkspaceError.invalid("Choose an existing working directory.")
    static let workspaceAssistantParentRequired = WorkspaceError.invalid("The workspace assistant must belong to a workspace.")
    static let chatMediaParentRequired = WorkspaceError.invalid("Chat media must belong to a chat.")
    static let conversationMachineChanged = WorkspaceError.invalid("The conversation's execution machine changed. Select it again.")
    static let invalidMeetingConversation = WorkspaceError.invalid("Invalid meeting conversation.")
    static let meetingResourceConflict = WorkspaceError.invalid("Meeting resource conflicts with an existing item.")
    static let meetingMessageConflict = WorkspaceError.invalid("Meeting update conflicts with a chat message.")
    static let unsupportedPinTarget = WorkspaceError.invalid("Pin a chat message, attachment, note, or command output.")
    static let userControlledPin = WorkspaceError.invalid("This output's pin is controlled by the user.")
}

// MARK: - Moves and undo

extension WorkspaceError {
    static let moveSelectionRequired = WorkspaceError.invalid("Select items to move.")

    static func workspaceDestinationInUse(_ path: String) -> WorkspaceError {
        .invalid("A workspace item already uses \(path).")
    }

    static let runningMessageDeletion = WorkspaceError.invalid("Stop the active reply before deleting this message.")
    static let resourceUndoUnavailable = WorkspaceError.invalid("Nothing to undo in the selected resource.")
    static let newerChangeMustBeUndone = WorkspaceError.invalid("Undo the newer change to the affected resources first.")
    static let undoUnavailable = WorkspaceError.invalid("Nothing to undo.")
    static let undoMoveCycle = WorkspaceError.invalid("Cannot undo this move while its original parent is inside the resource.")
    static let droppedFileLocationChanged = WorkspaceError.invalid("The item’s location changed after the drop.")
    static let copiedFileHasChildren = WorkspaceError.invalid("Move the copy’s workspace children before undoing.")
    static let originalFolderInsideBranch = WorkspaceError.invalid("The original folder is inside the file’s workspace branch.")
    static let undoResourceIDConflict = WorkspaceError.invalid("Cannot undo: a resource with this ID already exists.")
    static let binaryFileChanged = WorkspaceError.invalid("The binary file changed outside Sting.")
    static let editedMessageChanged = WorkspaceError.invalid("The message changed after that edit.")
    static let deletedConversationChanged = WorkspaceError.invalid("The conversation changed after that deletion.")
}

// MARK: - Connections and views

extension WorkspaceError {
    static let sshMachineRequired = WorkspaceError.invalid("Select an SSH machine first.")
    static let proxyConnectionRequired = WorkspaceError.invalid("Connect this proxy before sending a message")
    static let unknownViewKind = WorkspaceError.invalid("Unknown view kind")
    static let desktopViewOpenFailed = WorkspaceError.invalid("The desktop did not open the requested view")
    static let desktopArrangementFailed = WorkspaceError.invalid("The desktop could not apply the arrangement. A requested pane may be unavailable; no layout changes were applied.")
    static let replyDisplayLimitExceeded = WorkspaceError.invalid("Response exceeded the 256 KiB display limit.")
    static let textRequired = WorkspaceError.invalid("Enter some text first")
}

// MARK: - Collectors and terminals

extension WorkspaceError {
    static let computedColumnLimitExceeded = WorkspaceError.invalid("This resource has reached its computed-column limit.")
    static let collectorMachineRequired = WorkspaceError.invalid("A collector must run on a machine.")
    static let activeCollectorLimitExceeded = WorkspaceError.invalid("Too many active collectors.")
    static let remoteConnectionUnavailable = WorkspaceError.invalid("The remote connection is no longer available.")
    static let vmTaskRequiresGuestCommand = WorkspaceError.invalid("This task uses a VM. Ask its agent to run commands in the guest.")
    static let invalidCommandInput = WorkspaceError.invalid("Command exceeds 64 KiB or contains NUL.")
    static let terminalNotRunning = WorkspaceError.invalid("This terminal is no longer running.")
}

// MARK: - Conversation editing

extension WorkspaceError {
    static let conversationMissing = WorkspaceError.invalid("This conversation no longer exists.")
    static let conversationEditConflict = WorkspaceError.invalid("The conversation changed. Copy your edits and reopen Conversation JSON.")
    static let invalidConversationStructure = WorkspaceError.invalid("Edit the text of existing message blocks. The JSON structure must be preserved.")
    static let contentBlockCountChanged = WorkspaceError.invalid("The number of content blocks changed.")
    static let messageTooLarge = WorkspaceError.invalid("Message exceeds 256 KiB.")
    static let immutableConversationMetadata = WorkspaceError.invalid("Edit message text. IDs, prompts, queue records and tool history describe the recorded run.")
    static let runningMessageEdit = WorkspaceError.invalid("Wait for this reply to finish before editing it.")
    static let messageMissing = WorkspaceError.invalid("A message no longer exists.")
}
